import CoreLocation
import Foundation
import HealthKit
import Observation
import WatchKit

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

    enum Phase { case idle, waitingForPhone, countdown, running, paused, finished }

    private(set) var phase: Phase = .idle
    private(set) var plan: PlanDay?
    /// Timing for the current run (shared with the iPhone's own runs).
    private(set) var clock: RunClock?
    var timeline: Timeline? { clock?.timeline }
    private(set) var heartRate: Double = 0
    private(set) var distance: Double = 0
    private(set) var summary: RunRecord?
    /// Recent pace in seconds per metre (last ~30 s), nil until there's enough distance.
    var pace: Double? { clock?.pace }
    /// When the 3-2-1 before a run ends.
    private(set) var countdownEnd: Date?
    /// True while the phone is connected to this run.
    private(set) var phoneConnected = false

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var routeBuilder: HKWorkoutRouteBuilder?
    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private let speaker = CueSpeaker()
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var lastStatusSent = Date.distantPast
    @ObservationIgnored private var startDate = Date()
    @ObservationIgnored private var speechOnPhone = false
    /// When music on the watch was first heard, while it keeps playing.
    @ObservationIgnored private var musicSince: Date?
    @ObservationIgnored private var lastListened = Date.distantPast
    /// The iPhone asked for this run, and shows a "Starting" screen until it hears back.
    @ObservationIgnored private var phoneIsWaiting = false
    /// Distance from before a recovery whose workout session couldn't be recovered too.
    @ObservationIgnored private var earlierDistance: Double = 0
    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var recoveries = 0
    /// Tries to reach the iPhone until it answers.
    @ObservationIgnored private var connecting: Task<Void, Never>?
    /// The connected iPhone answers each cue (older versions of its app don't).
    @ObservationIgnored private var phoneConfirmsCues = false
    /// The cue the iPhone hasn't said it's playing yet.
    @ObservationIgnored private var unconfirmedCue: (id: String, text: String, basic: Bool)?

    var isActive: Bool { phase == .running || phase == .paused }

    private override init() {
        super.init()
        ProgressStore.shared.onStartRequest = { [weak self] day in self?.startRequestedByPhone(day) }
    }

    func activeElapsed(at date: Date = .now) -> Double { clock?.elapsed(at: date) ?? 0 }

    // MARK: Authorization

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKQuantityType.workoutType(), HKSeriesType.workoutRoute()]
        let read: Set<HKObjectType> = [
            HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.activeEnergyBurned),
        ]
        try? await health.requestAuthorization(toShare: share, read: read)
        location.requestWhenInUseAuthorization()
    }

    // MARK: Starting from the phone

    /// The phone launched us via HKHealthStore.startWatchApp. Its message saying which
    /// day to run usually arrives right after; if it doesn't, run the next planned day.
    func handlePhoneLaunch() {
        if isActive { answerPhone() }
        guard !isActive, phase != .waitingForPhone, phase != .countdown else { return }
        phase = .waitingForPhone
        Task {
            try? await Task.sleep(for: .seconds(4))
            guard phase == .waitingForPhone else { return }
            phase = .idle
            if let day = ProgressStore.shared.nextDay { await start(day, startedFromPhone: true) }
        }
    }

    private func startRequestedByPhone(_ day: PlanDay) {
        if isActive { answerPhone() }
        guard !isActive, phase != .countdown else { return }
        phase = .idle
        Task { await start(day, startedFromPhone: true) }
    }

    /// Tells the iPhone, which is waiting, that a run is going here, and connects to it.
    private func answerPhone() {
        if !phoneConnected { connect(after: 0) }
        guard let day = plan else { return }
        Task {
            // Repeated, because a message can get lost and saying it twice does no harm.
            for _ in 0..<10 {
                guard isActive, !phoneConnected else { return }
                ProgressStore.shared.tellPhoneRunBegan(day)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: Controls

    /// Action button: start the next planned run.
    func startNext() {
        guard !isActive, phase != .countdown, let day = ProgressStore.shared.nextDay else { return }
        summary = nil
        Task { await start(day) }
    }

    /// Sets the run up, counts down 3-2-1 with the sensors warming up, then starts it.
    func start(_ day: PlanDay, startedFromPhone: Bool = false) async {
        guard !isActive, phase != .countdown else { return }
        let settings = ProgressStore.shared.settings
        plan = day
        phoneIsWaiting = startedFromPhone
        musicSince = nil
        clock = RunClock(plan: day)
        summary = nil
        heartRate = 0
        distance = 0
        earlierDistance = 0
        recoveries = 0
        startDate = .now
        phoneConnected = false
        speechOnPhone = CueRouting.speakOnPhone(output: settings.cueOutput, startedFromPhone: startedFromPhone,
                                                musicOnWatch: false)   // see listenForMusic

        phoneConfirmsCues = false
        CueLog.startRun(day.title)

        makeSession()
        startLocation()
        speaker.prepare(settings: settings, speechOnPhone: speechOnPhone)

        let seconds = 3
        countdownEnd = .now.addingTimeInterval(Double(seconds))
        phase = .countdown
        for _ in 0..<seconds {
            speaker.countdownTick()
            listenForMusic()
            try? await Task.sleep(for: .seconds(1))
            guard phase == .countdown else { return }   // cancelled
        }
        begin()
    }

    private func makeSession() {
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        do {
            let s = try HKWorkoutSession(healthStore: health, configuration: config)
            adopt(s, configuration: config)
            s.prepare()
        } catch {
            // No Health permission: still run the timer and cues.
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
        location.startUpdatingLocation()
    }

    private func begin() {
        countdownEnd = nil
        startDate = .now
        session?.startActivity(with: startDate)
        clock?.start(at: startDate)
        phase = .running
        startTicker()
        if speechOnPhone { CueLog.add("Started from iPhone. Music on the watch: \(speaker.musicPlaying ? "yes" : "no")") }

        // HealthKit setup finishes in the background so a slow or failing HealthKit
        // never delays the timer, the cues or connecting to the phone.
        if let b = builder {
            let start = startDate
            Task { try? await b.beginCollection(at: start) }
        }
        connect(after: 0)
        if phoneIsWaiting { phoneIsWaiting = false; answerPhone() }
        save()
        tick()
    }

    /// Mirrors the run to the iPhone, trying again for as long as the run goes on: the
    /// iPhone may be out of reach now and back later. Without one it fails quietly.
    private func connect(after delay: Double) {
        guard let s = session else { return }
        connecting?.cancel()
        connecting = Task {
            var failures = 0
            var delay = delay
            while true {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, isActive, session === s, !phoneConnected else { return }
                // Starting can succeed with no iPhone there, or fail because it's already
                // mirroring. Only a message that gets through shows they're connected.
                try? await s.startMirroringToCompanionDevice()
                if let data = statusData(), (try? await s.sendToRemoteWorkoutSession(data: data)) != nil {
                    guard !Task.isCancelled, session === s else { return }
                    phoneConnected = true
                    CueLog.add("Connected to iPhone")
                    return
                }
                failures += 1
                if failures == 1 { CueLog.add("iPhone not connected") }
                delay = WatchStart.retryDelay(failures: failures)
            }
        }
    }

    private func connectionLost(_ s: HKWorkoutSession) {
        guard session === s, phoneConnected else { return }
        phoneConnected = false
        phoneConfirmsCues = false
        CueLog.add("Lost the iPhone")
        connect(after: WatchStart.retryDelay(failures: 1))
    }

    // MARK: Recovery

    /// Writes the run to disk, so it can carry on if the app goes away.
    private func save() {
        guard isActive, let clock else { return }
        lastSaved = .now
        RunRecovery.save(SavedRun(clock: clock.saved, startDate: startDate, savedAt: lastSaved,
                                  distance: distance, speechOnPhone: speechOnPhone, recoveries: recoveries))
    }

    /// Called at launch. If the app went away during a run, carries it on; if that was
    /// too long ago, saves the run as it stood.
    func recoverIfNeeded() {
        guard phase == .idle || phase == .waitingForPhone, let saved = RunRecovery.load() else { return }
        guard RunRecovery.shouldResume(saved), var restored = RunClock(saved.clock) else {
            // History first: Health may be slow to answer, or never do.
            if let record = RunRecovery.record(of: saved, source: .watch) { ProgressStore.shared.add(record) }
            RunRecovery.clear()
            Task { await saveEarlierWorkout(saved) }
            return
        }
        let missedCue = restored.isRunning ? restored.catchUp(at: .now, distance: saved.distance) : nil
        plan = restored.plan
        clock = restored
        summary = nil
        heartRate = 0
        distance = saved.distance
        earlierDistance = 0
        startDate = saved.startDate
        speechOnPhone = saved.speechOnPhone
        phoneConnected = false
        recoveries = saved.recoveries + 1
        phase = restored.isRunning ? .running : .paused
        CueLog.add("Run picked up again")
        save()
        speaker.prepare(settings: ProgressStore.shared.settings, speechOnPhone: speechOnPhone)
        startLocation()
        startTicker()
        if let missedCue { fire(missedCue) }
        Task { await recoverSession() }
    }

    /// Reattaches the workout session, which outlives a crash. Without one the app would
    /// stop with the wrist down, so if there's none to recover this starts another.
    private func recoverSession() async {
        let recovered = try? await health.recoverActiveWorkoutSession()
        guard isActive else { recovered?.end(); return }   // ended meanwhile
        if let s = recovered {
            adopt(s, configuration: s.workoutConfiguration)
            // The crash may have hit between our pause and the session's, or the reverse.
            if phase == .paused, s.state == .running { s.pause() }
            if phase == .running, s.state == .paused { s.resume() }
        } else {
            earlierDistance = distance
            makeSession()
            let now = Date.now
            session?.startActivity(with: now)
            if phase == .paused { session?.pause() }
            try? await builder?.beginCollection(at: now)
        }
        connect(after: 0)
    }

    /// Saves the Health workout of a run that was dropped too long ago to carry on.
    private func saveEarlierWorkout(_ saved: SavedRun) async {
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

    func pause() {
        guard phase == .running else { return }
        clock?.pause(at: .now)
        phase = .paused
        session?.pause()
        announce("Paused.")
        save()
        sendStatus()
    }

    func resume() {
        guard phase == .paused else { return }
        clock?.resume(at: .now)
        phase = .running
        session?.resume()
        announce("Resuming.")
        save()
        sendStatus()
    }

    /// Jump to the start of the next segment (its start cue fires).
    func skipSegment() {
        guard isActive else { return }
        clock?.skip(at: .now)
        save()
        sendStatus()
        tick()
    }

    /// Ends the 3-2-1 early and starts the run now.
    func skipCountdown() {
        guard phase == .countdown else { return }
        begin()
    }

    /// Stops a run during its 3-2-1, without saving anything.
    func cancelCountdown() {
        guard phase == .countdown else { return }
        countdownEnd = nil
        phase = .idle
        location.stopUpdatingLocation()
        speaker.stop()
        session?.end()
        session = nil; builder = nil; routeBuilder = nil
        plan = nil; clock = nil
    }

    func end() {
        if phase == .countdown { cancelCountdown(); return }
        guard let t = timeline, isActive else { return }
        finish(completed: t.isFinished(at: activeElapsed() + 1))
    }

    #if DEBUG
    func debugJump(to seconds: Double) {
        guard isActive else { return }
        clock?.jump(to: seconds, at: .now)
        tick()
    }

    /// Made-up readings, which the simulator has no sensors for.
    func showDemoMetrics() {
        heartRate = 152
        distance = 910
        // `-demoPace 0.6` sets the pace, in seconds per metre.
        let pace = UserDefaults.standard.double(forKey: "demoPace")
        clock?.record(distance: distance - 20 / (pace > 0 ? pace : 0.42), at: .now.addingTimeInterval(-20))
        clock?.record(distance: distance, at: .now)
    }

    func showDemoSummary(_ day: PlanDay) {
        plan = day
        let intervals = day.segments.enumerated().map { i, seg in
            IntervalSplit(kind: seg.kind, seconds: seg.seconds,
                          meters: Double(seg.seconds) / (seg.kind.isRun ? 0.33 + Double(i % 3) * 0.02 : 0.75))
        }
        let meters = intervals.compactMap(\.meters).reduce(0, +)
        summary = RunRecord(dayID: day.id, date: .now, activeSeconds: day.totalSeconds, distanceMeters: meters,
                            averageHeartRate: 148, completed: true, source: .watch, intervals: intervals)
    }
    #endif

    func dismissSummary() {
        summary = nil
        plan = nil
        clock = nil
        phase = .idle
    }

    // MARK: Cues

    /// Moves the cues here for the rest of the run if music is playing on the watch. For
    /// good, because the music may pause, or be paused by a cue in headphones mode.
    /// It has to have been playing for a moment: a notification's sound doesn't count.
    private func listenForMusic() {
        let settings = ProgressStore.shared.settings
        guard speechOnPhone,
              !CueRouting.speakOnPhone(output: settings.cueOutput, startedFromPhone: true, musicOnWatch: true)
        else { return }
        lastListened = .now
        guard speaker.musicPlaying else { musicSince = nil; return }
        let since = musicSince ?? .now
        musicSince = since
        guard Date.now.timeIntervalSince(since) >= CueRouting.musicAfter else { return }
        speakHere(because: "Music on the watch")
    }

    private func speakHere(because reason: String) {
        guard speechOnPhone else { return }
        speechOnPhone = false
        CueLog.add("\(reason), so cues play here")
        speaker.prepare(settings: ProgressStore.shared.settings, speechOnPhone: false)
    }

    /// The iPhone has no headphones: say this cue here, and the rest of them.
    fileprivate func cueDeclined(id: String) {
        guard let cue = unconfirmedCue, cue.id == id else { return }
        unconfirmedCue = nil
        speakHere(because: "No headphones on the iPhone")
        speaker.say(cue.text, basic: cue.basic)
    }

    /// Speak on the phone when that's the chosen output and it's connected; otherwise here.
    /// `basic`: when to run or walk, which is worth repeating for longer if it can't be heard.
    private func announce(_ text: String, basic: Bool = false) {
        listenForMusic()
        guard phoneConnected, speechOnPhone, let s = session else {
            unconfirmedCue = nil
            speaker.say(text, basic: basic)
            return
        }
        let id = UUID().uuidString
        unconfirmedCue = (id, text, basic)
        let data = LiveMessage.cue(text, id: id, basic: basic).data
        Task {
            do { try await s.sendToRemoteWorkoutSession(data: data) }
            catch {   // phone dropped out: fall back to the watch
                connectionLost(s)
                guard unconfirmedCue?.id == id else { return }
                unconfirmedCue = nil
                CueLog.add("Couldn't reach iPhone: \(text)")
                speaker.say(text, basic: basic)
                return
            }
            CueLog.add("Sent to iPhone: \(text)")
            // Sent isn't heard: if the phone doesn't say it's playing, say it here. Not at
            // the end of a run, when the connection closes before it can answer.
            guard phoneConfirmsCues, phase != .finished else { return }
            try? await Task.sleep(for: .seconds(2.5))
            guard unconfirmedCue?.id == id, phase != .finished else { return }
            unconfirmedCue = nil
            CueLog.add("iPhone didn't play it: \(text)")
            speaker.say(text, basic: basic)
        }
    }

    fileprivate func cuePlaying(id: String) {
        guard unconfirmedCue?.id == id else { return }
        unconfirmedCue = nil
        CueLog.add("iPhone is playing it")
    }

    private func fire(_ cue: Timeline.Cue) {
        let settings = ProgressStore.shared.settings
        speaker.haptic(cue.haptic)
        guard let text = cue.spoken(settings.voiceCueLevel, motivation: settings.motivation) else { return }
        let front = WKApplication.shared().applicationState == .active
        CueLog.add("Due at \(Format.clock(cue.at))\(front ? "" : ", app not in front"): \(text)")
        announce(text, basic: cue.basic)
    }

    // MARK: Ticking

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        if Date.now.timeIntervalSince(lastSaved) > 5 { save() }
        if speechOnPhone, Date.now.timeIntervalSince(lastListened) >= 1 { listenForMusic() }
        let settings = ProgressStore.shared.settings
        guard phase == .running, let r = clock?.tick(at: .now, distance: distance, voice: settings.voiceCueLevel,
                                                      motivation: settings.motivation) else { return }
        if let cue = r.cue { fire(cue) }
        if r.countdownTick { speaker.countdownTick() }
        if Date.now.timeIntervalSince(lastStatusSent) > 5 { sendStatus() }
        if r.finished { finish(completed: true) }
    }

    private func sendStatus() {
        guard phoneConnected, let s = session, let data = statusData() else { return }
        lastStatusSent = .now
        Task {
            do { try await s.sendToRemoteWorkoutSession(data: data) }
            catch { connectionLost(s) }
        }
    }

    private func statusData() -> Data? {
        guard let plan, let clock else { return nil }
        let status = LiveStatus(dayID: plan.id, paused: phase == .paused, accumulated: clock.accumulated,
                                resumedAt: clock.resumedAt, heartRate: heartRate, distance: distance,
                                pace: clock.pace)
        return LiveMessage.status(status).data
    }

    private func finish(completed: Bool) {
        guard let plan else { return }
        ticker?.invalidate()
        ticker = nil
        connecting?.cancel()
        let active = clock?.stop(at: .now) ?? 0
        phase = .finished
        RunRecovery.clear()
        location.stopUpdatingLocation()
        if !completed { announce("Workout ended.") }
        speaker.stopWhenDone()

        let avgHR = builder.flatMap(Self.averageHeartRate)
        let intervals = clock?.intervals(activeSeconds: active, distance: distance) ?? []
        let record = RunRecord(dayID: plan.id, date: startDate, activeSeconds: active,
                               distanceMeters: distance > 0 ? distance : nil,
                               averageHeartRate: avgHR, completed: completed, source: .watch,
                               intervals: intervals)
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
            if let m = stats.sumQuantity()?.doubleValue(for: .meter()) { distance = earlierDistance + m }
            clock?.record(distance: distance, at: .now)
        default: break
        }
    }

    fileprivate func ingest(_ locations: [CLLocation]) {
        guard isActive, let rb = routeBuilder else { return }
        let good = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !good.isEmpty else { return }
        Task { try? await rb.insertRouteData(good) }
    }

    fileprivate func receive(_ message: LiveMessage) {
        switch message {
        case .command(let command): handle(command)
        case .confirmsCues:   // the iPhone has just connected
            phoneConfirmsCues = true
            phoneConnected = true
            sendStatus()
        case .cuePlaying(let id): cuePlaying(id: id)
        case .cueDeclined(let id): cueDeclined(id: id)
        case .status, .cue, .finished: break
        }
    }

    private func handle(_ command: RemoteCommand) {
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
        let messages = data.compactMap { LiveMessage(data: $0) }
        Task { @MainActor in messages.forEach(self.receive) }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.connectionLost(s) }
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
