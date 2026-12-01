import CoreLocation
import Foundation
import HealthKit
import Observation

/// Runs one C25K session on the watch: keeps the app alive with an HKWorkoutSession
/// (so cues fire with the wrist down / screen off), tracks HR + GPS distance + route,
/// fires cues from the Timeline, and saves the result to Health and ProgressStore.
///
/// When the iPhone is nearby the session is mirrored to it: the phone shows a live
/// view, can send pause/resume/skip/end, and can be the device that speaks the cues.
/// The watch always owns the timing.
@MainActor
@Observable
final class WorkoutManager: NSObject {
    static let shared = WorkoutManager()

    enum Phase { case idle, waitingForPhone, running, paused, finished }

    private(set) var phase: Phase = .idle
    private(set) var plan: PlanDay?
    private(set) var timeline: Timeline?
    private(set) var heartRate: Double = 0
    private(set) var distance: Double = 0
    private(set) var summary: RunRecord?
    /// True while the phone is connected to this run.
    private(set) var phoneConnected = false

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var routeBuilder: HKWorkoutRouteBuilder?
    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private let speaker = CueSpeaker()
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var accumulated: Double = 0
    @ObservationIgnored private var resumedAt: Date?
    @ObservationIgnored private var lastCueCheck: Double = -1
    @ObservationIgnored private var lastStatusSent = Date.distantPast
    @ObservationIgnored private var startDate = Date()
    @ObservationIgnored private var speechOnPhone = false

    var isActive: Bool { phase == .running || phase == .paused }

    private override init() {
        super.init()
        ProgressStore.shared.onStartRequest = { [weak self] day in self?.startRequestedByPhone(day) }
    }

    func activeElapsed(at date: Date = .now) -> Double {
        accumulated + (resumedAt.map { date.timeIntervalSince($0) } ?? 0)
    }

    // MARK: Authorization

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKQuantityType.workoutType(), HKSeriesType.workoutRoute()]
        let read: Set<HKObjectType> = [
            HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.activeEnergyBurned), HKQuantityType.workoutType(),
        ]
        try? await health.requestAuthorization(toShare: share, read: read)
        location.requestWhenInUseAuthorization()
    }

    // MARK: Starting from the phone

    /// The phone launched us via HKHealthStore.startWatchApp. Its message saying which
    /// day to run usually arrives right after; if it doesn't, run the next planned day.
    func handlePhoneLaunch() {
        guard !isActive, phase != .waitingForPhone else { return }
        phase = .waitingForPhone
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard phase == .waitingForPhone else { return }
            phase = .idle
            if let day = ProgressStore.shared.nextDay { await start(day, startedFromPhone: true) }
        }
    }

    private func startRequestedByPhone(_ day: PlanDay) {
        guard !isActive else { return }
        phase = .idle
        Task { await start(day, startedFromPhone: true) }
    }

    // MARK: Controls

    func start(_ day: PlanDay, startedFromPhone: Bool = false) async {
        guard !isActive else { return }
        let settings = ProgressStore.shared.settings
        plan = day
        timeline = Timeline(plan: day)
        summary = nil
        heartRate = 0
        distance = 0
        accumulated = 0
        lastCueCheck = -1
        startDate = .now
        phoneConnected = false
        speechOnPhone = settings.cueOutput == .phone || (settings.cueOutput == .auto && startedFromPhone)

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
            s.startActivity(with: startDate)
        } catch {
            // No Health permission: still run the timer and cues.
            session = nil
            builder = nil
        }

        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .fitness
        location.startUpdatingLocation()

        speaker.prepare(settings: settings, speechOnPhone: speechOnPhone)
        resumedAt = .now
        phase = .running
        startTicker()

        // HealthKit setup finishes in the background so a slow or failing HealthKit
        // never delays the timer and cues. Then mirror to the phone if it's around;
        // without a phone that just fails quietly.
        if let s = session, let b = builder {
            let start = startDate
            Task {
                try? await b.beginCollection(at: start)
                do {
                    try await s.startMirroringToCompanionDevice()
                    phoneConnected = true
                    sendStatus()
                } catch {
                    phoneConnected = false
                }
            }
        }
        tick()
    }

    func pause() {
        guard phase == .running else { return }
        accumulated = activeElapsed()
        resumedAt = nil
        phase = .paused
        session?.pause()
        announce("Paused.")
        sendStatus()
    }

    func resume() {
        guard phase == .paused else { return }
        resumedAt = .now
        phase = .running
        session?.resume()
        announce("Resuming.")
        sendStatus()
    }

    /// Jump to the start of the next segment (its start cue fires).
    func skipSegment() {
        guard let t = timeline, isActive else { return }
        let now = activeElapsed()
        let target = Double(t.nextSegmentStart(after: now))
        accumulated += target - now
        lastCueCheck = target - 0.01
        sendStatus()
        tick()
    }

    func end() {
        guard let t = timeline, isActive else { return }
        finish(completed: t.isFinished(at: activeElapsed() + 1))
    }

    func dismissSummary() {
        summary = nil
        plan = nil
        timeline = nil
        phase = .idle
    }

    // MARK: Cues

    /// Speak on the phone when that's the chosen output and it's connected; otherwise here.
    private func announce(_ text: String) {
        guard phoneConnected, speechOnPhone, let s = session else {
            speaker.say(text)
            return
        }
        let data = LiveMessage.cue(text).data
        Task {
            do { try await s.sendToRemoteWorkoutSession(data: data) }
            catch { speaker.say(text) }   // phone dropped out: fall back to the watch
        }
    }

    private func fire(_ cue: Timeline.Cue) {
        speaker.haptic(cue.haptic)
        if ProgressStore.shared.settings.voiceCues { announce(cue.text) }
    }

    // MARK: Ticking

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard phase == .running, let t = timeline else { return }
        let e = activeElapsed()
        let due = t.cues(after: lastCueCheck, through: e)
        lastCueCheck = e
        // If several are due at once (e.g. after a skip), only the latest is relevant.
        if let cue = due.last { fire(cue) }
        if Date.now.timeIntervalSince(lastStatusSent) > 5 { sendStatus() }
        if t.isFinished(at: e) { finish(completed: true) }
    }

    private func sendStatus() {
        guard phoneConnected, let s = session, let plan else { return }
        lastStatusSent = .now
        let status = LiveStatus(dayID: plan.id, paused: phase == .paused, accumulated: accumulated,
                                resumedAt: resumedAt, heartRate: heartRate, distance: distance)
        let data = LiveMessage.status(status).data
        Task { try? await s.sendToRemoteWorkoutSession(data: data) }
    }

    private func finish(completed: Bool) {
        guard let plan else { return }
        ticker?.invalidate()
        ticker = nil
        let active = Int(min(activeElapsed(), Double(plan.totalSeconds)))
        accumulated = Double(active)
        resumedAt = nil
        phase = .finished
        location.stopUpdatingLocation()
        if !completed { announce("Workout ended.") }
        // Let the final phrase finish before releasing audio.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [speaker] in speaker.stop() }

        let avgHR = builder?.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        let record = RunRecord(dayID: plan.id, date: startDate, activeSeconds: active,
                               distanceMeters: distance > 0 ? distance : nil,
                               averageHeartRate: avgHR, completed: completed, source: .watch)
        summary = record
        ProgressStore.shared.add(record)

        let s = session, b = builder, rb = routeBuilder, connected = phoneConnected
        session = nil; builder = nil; routeBuilder = nil; phoneConnected = false
        let meta: [String: Any] = ["C25KDay": plan.id, HKMetadataKeyIndoorWorkout: false]
        Task {
            if connected { try? await s?.sendToRemoteWorkoutSession(data: LiveMessage.finished(record).data) }
            s?.end()
            guard let b else { return }
            try? await b.addMetadata(meta)
            try? await b.endCollection(at: .now)
            if let workout = try? await b.finishWorkout(), let rb {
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
            distance = stats.sumQuantity()?.doubleValue(for: .meter()) ?? distance
        default: break
        }
    }

    fileprivate func ingest(_ locations: [CLLocation]) {
        guard isActive, let rb = routeBuilder else { return }
        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !good.isEmpty else { return }
        Task { try? await rb.insertRouteData(good) }
    }

    fileprivate func handle(_ command: RemoteCommand) {
        switch command {
        case .pause: pause()
        case .resume: resume()
        case .skip: skipSegment()
        case .end: end()
        }
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, CLLocationManagerDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let commands = data.compactMap { LiveMessage(data: $0) }.compactMap { m -> RemoteCommand? in
            if case .command(let c) = m { return c } else { return nil }
        }
        Task { @MainActor in commands.forEach(self.handle) }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.phoneConnected = false }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let stats = types.compactMap { $0 as? HKQuantityType }.compactMap { b.statistics(for: $0) }
        Task { @MainActor in stats.forEach(self.ingest) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.ingest(locations) }
    }
}
