import CoreLocation
import Foundation
import HealthKit
import UIKit

/// A run on the iPhone alone, no watch. An iOS 26 HKWorkoutSession keeps the app
/// running with the screen locked and saves the workout to Health; GPS measures
/// distance and records the route; cues play through PhoneSpeaker. Timing comes from
/// the same RunClock the watch uses.
///
/// Reports through `onStatus` (the same LiveStatus a watch run sends, so the live
/// screen works for both) and `onFinish`.
@MainActor
final class PhoneRunner: NSObject {
    var onStatus: ((LiveStatus) -> Void)?
    var onFinish: ((RunRecord) -> Void)?

    private let health: HKHealthStore
    private let speaker: PhoneSpeaker
    private var clock: RunClock
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?
    private let location = CLLocationManager()
    private var ticker: Timer?
    private var startDate = Date()
    private var heartRate: Double = 0
    /// Distance from HealthKit (iPhone motion sensors), and from summing GPS fixes.
    private var healthDistance: Double = 0
    private var gpsDistance: Double = 0
    private var lastFix: CLLocation?
    private var finished = false

    private var paused: Bool { !clock.isRunning }
    /// HealthKit's figure when it has one, otherwise GPS.
    private var distance: Double { healthDistance > 0 ? healthDistance : gpsDistance }

    init(plan: PlanDay, health: HKHealthStore, speaker: PhoneSpeaker) {
        self.health = health
        self.speaker = speaker
        self.clock = RunClock(plan: plan)
        super.init()
    }

    func start() {
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        do {
            let s = try HKWorkoutSession(healthStore: health, configuration: config)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: config)
            s.delegate = self
            b.delegate = self
            session = s
            builder = b
            routeBuilder = HKWorkoutRouteBuilder(healthStore: health, device: nil)
        } catch {
            // No Health permission: still run the timer, cues and GPS.
            session = nil
            builder = nil
        }

        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .fitness
        location.distanceFilter = 5
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.requestWhenInUseAuthorization()
        location.startUpdatingLocation()

        speaker.activate()
        startDate = .now
        session?.startActivity(with: startDate)
        clock.start(at: startDate)
        if let b = builder {
            let start = startDate
            Task { try? await b.beginCollection(at: start) }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    func handle(_ command: RemoteCommand) {
        guard !finished else { return }
        switch command {
        case .pause:
            guard !paused else { return }
            clock.pause(at: .now)
            session?.pause()
            say("Paused.")
        case .resume:
            guard paused else { return }
            clock.resume(at: .now)
            session?.resume()
            say("Resuming.")
        case .skip:
            clock.skip(at: .now)
            tick()
        case .end:
            finish(completed: clock.timeline.isFinished(at: clock.elapsed() + 1))
            return
        }
        publish()
    }

    #if DEBUG
    func debugJump(to seconds: Double) {
        clock.jump(to: seconds, at: .now)
        tick()
    }
    #endif

    // MARK: Ticking

    private func tick() {
        guard !finished else { return }
        let settings = ProgressStore.shared.settings
        let r = clock.tick(at: .now, distance: distance, motivation: settings.motivation)
        if let cue = r.cue, settings.voiceCues, let text = cue.spoken(motivation: settings.motivation) {
            say(text)
        }
        if r.finished { finish(completed: true); return }
        publish()
    }

    private func publish() {
        onStatus?(LiveStatus(dayID: clock.plan.id, paused: paused, accumulated: clock.accumulated,
                             resumedAt: clock.resumedAt, heartRate: heartRate, distance: distance,
                             pace: clock.pace))
    }

    private func say(_ text: String) {
        guard ProgressStore.shared.settings.voiceCues else { return }
        speaker.say(text)
    }

    private func finish(completed: Bool) {
        guard !finished else { return }
        finished = true
        ticker?.invalidate()
        ticker = nil
        location.stopUpdatingLocation()
        if !completed { say("Workout ended.") }
        let active = clock.stop(at: .now)
        let plan = clock.plan
        let avgHR = builder?.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        let record = RunRecord(dayID: plan.id, date: startDate, activeSeconds: active,
                               distanceMeters: distance > 0 ? distance : nil,
                               averageHeartRate: avgHR, completed: completed, source: .phone,
                               intervals: clock.intervals(activeSeconds: active, distance: distance))
        onFinish?(record)

        let s = session, b = builder, rb = routeBuilder
        session = nil; builder = nil; routeBuilder = nil
        let meta: [String: Any] = ["C25KDay": plan.id, HKMetadataKeyIndoorWorkout: false]
        let end = Date.now
        Task {
            s?.end()
            guard let b else { return }
            try? await b.addMetadata(meta)
            try? await b.endCollection(at: end)
            // Saving can fail while the phone is locked (Health data is protected);
            // the run is already in the app's own history, so retry once it's unlocked.
            var workout = try? await b.finishWorkout()
            if workout == nil {
                for await _ in NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification) {
                    workout = try? await b.finishWorkout()
                    break
                }
            }
            if let workout, let rb {
                _ = try? await rb.finishRoute(with: workout, metadata: nil)
            }
        }
    }

    // MARK: Incoming data

    fileprivate func ingest(_ stats: HKStatistics) {
        switch stats.quantityType {
        case HKQuantityType(.heartRate):
            heartRate = stats.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())) ?? heartRate
        case HKQuantityType(.distanceWalkingRunning):
            healthDistance = stats.sumQuantity()?.doubleValue(for: .meter()) ?? healthDistance
            clock.record(distance: distance, at: .now)
        default: break
        }
    }

    fileprivate func ingest(_ locations: [CLLocation]) {
        guard !finished else { return }
        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }
        guard !good.isEmpty else { return }
        if !paused {
            for fix in good {
                if let last = lastFix { gpsDistance += fix.distance(from: last) }
                lastFix = fix
            }
            if healthDistance == 0 { clock.record(distance: distance, at: .now) }
            if let rb = routeBuilder { Task { try? await rb.insertRouteData(good) } }
        } else {
            lastFix = good.last   // don't count movement while paused
        }
    }
}

extension PhoneRunner: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, CLLocationManagerDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let stats = types.compactMap { $0 as? HKQuantityType }.compactMap { b.statistics(for: $0) }
        Task { @MainActor in stats.forEach(self.ingest) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.ingest(locations) }
    }
}
