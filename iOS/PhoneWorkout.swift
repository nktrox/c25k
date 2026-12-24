import AVFoundation
import HealthKit
import Observation
import WatchConnectivity

/// iPhone side of a live run, in one of two modes:
///  • on the watch: this starts it remotely, receives the mirrored session (status,
///    cues, final record) and sends controls back;
///  • on the iPhone only: a PhoneRunner runs it here.
/// Either way the live screen reads `status`, and a Live Activity shows it on the
/// lock screen.
@MainActor
@Observable
final class PhoneWorkout: NSObject {
    static let shared = PhoneWorkout()

    private(set) var starting: PlanDay?
    private(set) var status: LiveStatus?
    private(set) var summary: RunRecord?
    var errorMessage: String?

    /// True while the current run is on this iPhone (no watch).
    private(set) var runningOnPhone = false

    var isPresenting: Bool { starting != nil || status != nil || summary != nil }

    /// the app is installed on a paired watch.
    var watchAvailable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    /// Where a run started from the iPhone happens, per Settings › Run with.
    var startsOnWatch: Bool {
        switch ProgressStore.shared.settings.runOn {
        case .auto: watchAvailable
        case .watch: true
        case .phone: false
        }
    }

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private let speaker = PhoneSpeaker()
    @ObservationIgnored private var local: PhoneRunner?
    @ObservationIgnored private let activity = RunActivityController()
    @ObservationIgnored private var activityTimer: Timer?

    private override init() {
        super.init()
        // Must be set at launch: iOS may launch the app in the background to hand over
        // a workout the watch has started mirroring (also for runs started on the watch).
        health.workoutSessionMirroringStartHandler = { [weak self] mirrored in
            Task { @MainActor in self?.attach(mirrored) }
        }
    }

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let types: Set<HKSampleType> = [HKQuantityType.workoutType(), HKSeriesType.workoutRoute()]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
                                       HKQuantityType(.activeEnergyBurned)]
        try? await health.requestAuthorization(toShare: types, read: read)
    }

    /// Start `day` where Settings says (`onWatch` overrides it).
    func start(_ day: PlanDay, onWatch: Bool? = nil) async {
        if onWatch ?? startsOnWatch {
            await startOnWatch(day)
        } else {
            startOnPhone(day)
        }
    }

    /// Run `day` on this iPhone, no watch.
    func startOnPhone(_ day: PlanDay) {
        guard !isPresenting else { return }
        makeRunner(day).start()
        startActivityUpdates()
    }

    /// Called at launch. If the app went away during an iPhone run, carries it on; if
    /// that was too long ago, saves the run as it stood.
    func recoverIfNeeded() {
        guard !isPresenting else { return }
        guard let saved = RunRecovery.load() else {
            activity.endLeftovers()
            return
        }
        if RunRecovery.shouldResume(saved), let day = C25KPlan.day(id: saved.clock.dayID) {
            makeRunner(day).resume(saved)
            startActivityUpdates()
        } else {
            // History first: Health may be slow to answer, or never do.
            if let record = RunRecovery.record(of: saved, source: .phone) { ProgressStore.shared.add(record) }
            RunRecovery.clear()
            activity.endLeftovers()
            Task { await PhoneRunner.saveEarlierWorkout(saved, health: health) }
        }
    }

    private func makeRunner(_ day: PlanDay) -> PhoneRunner {
        errorMessage = nil
        summary = nil
        let runner = PhoneRunner(plan: day, health: health, speaker: speaker)
        runner.onStatus = { [weak self] s in self?.status = s }
        runner.onFinish = { [weak self] record in self?.localFinished(record) }
        local = runner
        runningOnPhone = true
        return runner
    }

    private func localFinished(_ record: RunRecord) {
        ProgressStore.shared.add(record)
        summary = record
        status = nil
        local = nil
        stopActivityUpdates()
    }

    /// Launch the watch app into a running workout for `day`.
    func startOnWatch(_ day: PlanDay) async {
        guard !isPresenting else { return }
        errorMessage = nil
        summary = nil
        runningOnPhone = false
        starting = day

        guard WCSession.isSupported(), WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else {
            fail("Install Hello 5K on your Apple Watch, or choose “iPhone only” in Settings › Run with.")
            return
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        do {
            try await health.startWatchApp(toHandle: config)
        } catch {
            fail("Couldn't open Hello 5K on your watch. Make sure it's unlocked and on your wrist.")
            return
        }

        // Tell the watch which day to run (it falls back to the next planned day).
        for _ in 0..<16 {
            if ProgressStore.shared.requestWatchStart(day) { break }
            try? await Task.sleep(for: .milliseconds(250))
        }

        // Wait for the mirrored session to arrive.
        for _ in 0..<60 where status == nil && starting != nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if status == nil, starting != nil {
            fail("The run may have started on your watch, but the iPhone couldn't connect to it.")
        }
    }

    #if DEBUG
    /// Simulator testing: launch with `-demoLive w3d1` to show the live screen with sample data.
    func showDemoIfRequested() {
        // `-demoSummary w1d1` shows a made-up finished run for that day.
        if let id = UserDefaults.standard.string(forKey: "demoSummary"), let day = C25KPlan.day(id: id) {
            summary = RunRecord(dayID: id, date: .now, activeSeconds: day.totalSeconds, distanceMeters: 2400,
                                averageHeartRate: 148, completed: true, source: .phone)
            return
        }
        guard let id = UserDefaults.standard.string(forKey: "demoLive"), C25KPlan.day(id: id) != nil else { return }
        status = LiveStatus(dayID: id, paused: false, accumulated: 560, resumedAt: .now,
                            heartRate: 152, distance: 910, pace: 0.42)
    }
    #endif

    func send(_ command: RemoteCommand) {
        if let local { local.handle(command); return }
        guard let session else { return }
        let data = LiveMessage.command(command).data
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    func dismiss() {
        summary = nil
        starting = nil
        status = nil
        local = nil
        runningOnPhone = false
    }

    #if DEBUG
    /// Simulator testing: `-phoneRun w1d1` starts an iPhone-only run, `-startAt 290`
    /// jumps into it.
    func startPhoneRunIfRequested() {
        guard let id = UserDefaults.standard.string(forKey: "phoneRun"), let day = C25KPlan.day(id: id) else { return }
        startOnPhone(day)
        let at = UserDefaults.standard.double(forKey: "startAt")
        if at > 0 { local?.debugJump(to: at) }
    }
    #endif

    // MARK: Live Activity

    /// Keeps the lock-screen Live Activity in step with the run (both modes); it only
    /// pushes an update when the segment or pause state changes.
    private func startActivityUpdates() {
        activityTimer?.invalidate()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let s = self.status, let plan = s.plan else { return }
                self.activity.update(plan: plan, elapsed: s.elapsed(at: .now), paused: s.paused)
            }
        }
    }

    private func stopActivityUpdates() {
        activityTimer?.invalidate()
        activityTimer = nil
        activity.end()
    }

    private func fail(_ message: String) {
        starting = nil
        errorMessage = message
    }

    private func attach(_ mirrored: HKWorkoutSession) {
        session = mirrored
        mirrored.delegate = self
        speaker.activate()
        reply(.confirmsCues)
    }

    private func reply(_ message: LiveMessage) {
        guard let session else { return }
        Task { try? await session.sendToRemoteWorkoutSession(data: message.data) }
    }

    fileprivate func receive(_ message: LiveMessage) {
        switch message {
        case .status(let s):
            if status == nil { startActivityUpdates() }
            status = s
            starting = nil
        case .cue(let text, let id, let basic):
            let confirm = { [weak self] in if let id { self?.reply(.cuePlaying(id: id)) } }
            guard ProgressStore.shared.settings.voiceCues else { confirm(); return }
            // Without an answer the watch says it itself, so don't start late.
            speaker.say(text, basic: basic ?? false, startWithin: id == nil ? nil : 2, onStart: confirm)
        case .finished(let record):
            ProgressStore.shared.add(record)
            summary = record
            status = nil
            starting = nil
            stopActivityUpdates()
        case .command, .confirmsCues, .cuePlaying:
            break
        }
    }

    fileprivate func sessionEnded() {
        stopActivityUpdates()
        session = nil
        status = nil
        starting = nil
        speaker.release()
    }
}

extension PhoneWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        if to == .ended || to == .stopped {
            Task { @MainActor in self.sessionEnded() }
        }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap { LiveMessage(data: $0) }
        Task { @MainActor in messages.forEach(self.receive) }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.sessionEnded() }
    }
}

/// Speaks cues on the iPhone (to whatever headphones are connected), lowering music.
@MainActor
final class PhoneSpeaker {
    private let audio = CueAudio()
    private var delivery: CueDelivery!

    init() {
        audio.onIdle = { [weak self] in self?.deactivate() }
        let audio = audio
        delivery = CueDelivery(output: .init(
            activate: { _ in try AVAudioSession.sharedInstance().setActive(true) },
            play: { audio.play($0) },
            isPlaying: { audio.isPlaying },
            completed: { audio.completed },
            stop: { audio.stop() },
            release: { [weak self] in self?.deactivate() }))
    }

    func activate() {
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    /// `basic`: when to run or walk, which is worth repeating for longer if it can't be heard.
    func say(_ text: String, basic: Bool = false, startWithin: TimeInterval? = nil, onStart: (() -> Void)? = nil) {
        delivery.say(text, window: CueDelivery.window(basic: basic), startWithin: startWithin, onStart: onStart)
    }

    /// Lets go of the audio session, unless a cue is still going: that does so when it ends.
    func release() {
        if !delivery.isBusy { deactivate() }
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
