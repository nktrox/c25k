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
    /// Distance from before a recovery, when the workout session didn't come back too.
    private var earlierDistance: Double = 0
    /// The session came back after a recovery, so its total covers the whole run.
    private var sessionRecovered = false
    private var lastSaved = Date.distantPast
    private var recoveries = 0

    private var paused: Bool { !clock.isRunning }
    /// HealthKit's figure when it has one, otherwise GPS.
    private var distance: Double { earlierDistance + (healthDistance > 0 ? healthDistance : gpsDistance) }

    init(plan: PlanDay, health: HKHealthStore, speaker: PhoneSpeaker) {
        self.health = health
        self.speaker = speaker
        self.clock = RunClock(plan: plan)
        super.init()
    }

    func start() {
        makeSession()
        startLocation()
        speaker.activate()
        startDate = .now
        session?.startActivity(with: startDate)
        clock.start(at: startDate)
        if let b = builder {
            let start = startDate
            Task { try? await b.beginCollection(at: start) }
        }
        save()
        startTicker()
        tick()
    }

    private func makeSession() {
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        do {
            adopt(try HKWorkoutSession(healthStore: health, configuration: config), configuration: config)
        } catch {
            // No Health permission: still run the timer, cues and GPS.
            session = nil
            builder = nil
        }
    }

    private func adopt(_ s: HKWorkoutSession, configuration: HKWorkoutConfiguration) {
        let b = s.associatedWorkoutBuilder()
        b.dataSource = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: configuration)
        s.delegate = self
        b.delegate = self
        session = s
        builder = b
        routeBuilder = HKWorkoutRouteBuilder(healthStore: health, device: nil)
    }

    private func startLocation() {
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .fitness
        location.distanceFilter = 5
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.requestWhenInUseAuthorization()
        location.startUpdatingLocation()
    }

    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    // MARK: Recovery

    /// Writes the run to disk, so it can carry on if the app goes away.
    private func save() {
        guard !finished else { return }
        lastSaved = .now
        RunRecovery.save(SavedRun(clock: clock.saved, startDate: startDate, savedAt: lastSaved,
                                  distance: distance, recoveries: recoveries))
    }

    /// Instead of `start()`: carries on a run the app dropped.
    func resume(_ saved: SavedRun) {
        guard let restored = RunClock(saved.clock) else { return }
        clock = restored
        startDate = saved.startDate
        earlierDistance = saved.distance
        recoveries = saved.recoveries + 1
        let missedCue = clock.isRunning ? clock.catchUp(at: .now, distance: distance) : nil
        save()
        speaker.activate()
        startLocation()
        startTicker()
        let settings = ProgressStore.shared.settings
        if let text = missedCue?.spoken(settings.voiceCueLevel, motivation: settings.motivation) { say(text, basic: true) }
        publish()
        Task { await recoverSession() }
    }

    /// Reattaches the workout session if it outlived the app, or starts another.
    private func recoverSession() async {
        let recovered = try? await health.recoverActiveWorkoutSession()
        guard !finished else { recovered?.end(); return }
        if let s = recovered {
            adopt(s, configuration: s.workoutConfiguration)
            sessionRecovered = true
            if paused, s.state == .running { s.pause() }
            if !paused, s.state == .paused { s.resume() }
        } else {
            makeSession()
            let now = Date.now
            session?.startActivity(with: now)
            if paused { session?.pause() }
            try? await builder?.beginCollection(at: now)
        }
    }

    /// Saves the Health workout of a run that was dropped too long ago to carry on.
    static func saveEarlierWorkout(_ saved: SavedRun, health: HKHealthStore) async {
        guard let s = try? await health.recoverActiveWorkoutSession() else { return }
        let b = s.associatedWorkoutBuilder()
        s.end()
        try? await b.addMetadata(["C25KDay": saved.clock.dayID, HKMetadataKeyIndoorWorkout: false])
        try? await b.endCollection(at: saved.savedAt)
        _ = try? await b.finishWorkout()
    }

    private static func averageHeartRate(_ b: HKLiveWorkoutBuilder) -> Double? {
        b.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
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
        save()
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
        if Date.now.timeIntervalSince(lastSaved) > 5 { save() }
        let settings = ProgressStore.shared.settings
        let r = clock.tick(at: .now, distance: distance, voice: settings.voiceCueLevel, motivation: settings.motivation)
        if let cue = r.cue, let text = cue.spoken(settings.voiceCueLevel, motivation: settings.motivation) {
            say(text, basic: cue.basic)
        }
        if r.finished { finish(completed: true); return }
        publish()
    }

    private func publish() {
        onStatus?(LiveStatus(dayID: clock.plan.id, paused: paused, accumulated: clock.accumulated,
                             resumedAt: clock.resumedAt, heartRate: heartRate, distance: distance,
                             pace: clock.pace))
    }

    /// `basic`: when to run or walk, which is worth repeating for longer if it can't be heard.
    private func say(_ text: String, basic: Bool = false) {
        guard ProgressStore.shared.settings.voiceCues else { return }
        speaker.say(text, basic: basic)
    }

    private func finish(completed: Bool) {
        guard !finished else { return }
        finished = true
        RunRecovery.clear()
        ticker?.invalidate()
        ticker = nil
        location.stopUpdatingLocation()
        if !completed { say("Workout ended.") }
        let active = clock.stop(at: .now)
        let plan = clock.plan
        let avgHR = builder.flatMap(Self.averageHeartRate)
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
            if let m = stats.sumQuantity()?.doubleValue(for: .meter()), m > 0 {
                healthDistance = m
                if sessionRecovered { earlierDistance = 0 }
            }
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
