import AVFoundation
import HealthKit
import Observation
import os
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
    /// An alert about the last start.
    var notice: Notice?

    struct Notice { var title: String, message: String }

    /// True while the current run is on this iPhone (no watch).
    private(set) var runningOnPhone = false

    var isPresenting: Bool { starting != nil || status != nil || summary != nil }

    /// Hello 5K on the paired watch, as last checked.
    private(set) var watchApp = WatchStart.WatchApp.noWatch

    /// What the main Start button offers, per Settings › Run with and the watch.
    var startButton: WatchStart.Button {
        WatchStart.button(runOn: ProgressStore.shared.settings.runOn, watchApp: watchApp)
    }

    /// Where a run started from the iPhone happens.
    var startsOnWatch: Bool { startButton == .startOnWatch }

    private static let missingSinceKey = "watchMissingSince"

    func checkWatchApp() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let defaults = UserDefaults.standard
        var now = WatchStart.WatchApp.noWatch
        if WCSession.default.isPaired {
            if WCSession.default.isWatchAppInstalled {
                now = .installed
            } else {
                // Kept between launches, so the install steps don't take two minutes every time.
                var since = defaults.double(forKey: Self.missingSinceKey)
                if since == 0 {
                    since = Date.now.timeIntervalSince1970
                    defaults.set(since, forKey: Self.missingSinceKey)
                }
                now = .missing(seconds: max(0, Date.now.timeIntervalSince1970 - since))
            }
        }
        if case .missing = now {} else { defaults.removeObject(forKey: Self.missingSinceKey) }
        if now != watchApp { watchApp = now }
    }

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private let speaker = PhoneSpeaker()
    @ObservationIgnored private var local: PhoneRunner?
    @ObservationIgnored private let activity = RunActivityController()
    @ObservationIgnored private var activityTimer: Timer?
    /// When the watch said the run being started began.
    @ObservationIgnored private var beganAt: Date?
    /// Counts starts, so that a cancelled one stops waiting.
    @ObservationIgnored private var startAttempt = 0
    @ObservationIgnored private let log = Logger(subsystem: "Hello5K", category: "start")

    private override init() {
        super.init()
        // Must be set at launch: iOS may launch the app in the background to hand over
        // a workout the watch has started mirroring (also for runs started on the watch).
        health.workoutSessionMirroringStartHandler = { [weak self] mirrored in
            // Straight away, so that what the watch sends first isn't missed.
            mirrored.delegate = self
            Task { @MainActor in self?.attach(mirrored) }
        }
        ProgressStore.shared.onWatchStateChange = { [weak self] in self?.checkWatchApp() }
        checkWatchApp()
        ProgressStore.shared.onRunBegan = { [weak self] in
            guard let self, starting != nil, beganAt == nil else { return }
            beganAt = .now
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
        notice = nil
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
        notice = nil
        summary = nil
        runningOnPhone = false
        starting = day

        guard WCSession.isSupported(), WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else {
            fail("Install Hello 5K on your Apple Watch, or choose “iPhone only” in Settings › Run with.")
            return
        }

        startAttempt += 1
        let attempt = startAttempt
        beganAt = nil
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        var openFailed = false
        do {
            try await health.startWatchApp(toHandle: config)
        } catch {
            log.error("Opening the watch app failed: \(error.localizedDescription, privacy: .public)")
            openFailed = true
        }

        // Tell the watch which day to run (it falls back to the next planned day), then
        // wait for the mirrored session to arrive.
        let asked = Date.now
        var told = false
        while attempt == startAttempt, starting != nil, status == nil {
            if !told, beganAt == nil { told = ProgressStore.shared.requestWatchStart(day) }
            switch WatchStart.outcome(elapsed: Date.now.timeIntervalSince(asked), openFailed: openFailed,
                                      sinceBegan: beganAt.map { Date.now.timeIntervalSince($0) }) {
            case .wait:
                try? await Task.sleep(for: .milliseconds(250))
            case .startedNotConnected:
                log.notice("The run began on the watch, but its session hasn't connected")
                starting = nil
                notice = Notice(title: "Your run has started",
                                message: "It's running on your watch. The live view opens here if your iPhone connects to it.")
            case .noAnswer:
                starting = nil
                notice = Notice(title: "No answer from your watch",
                                message: "Check your watch. If the run is going there, you can carry on without the iPhone.")
            case .notOpened:
                fail("Couldn't open Hello 5K on your watch. Make sure it's unlocked and on your wrist.")
            }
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
        notice = Notice(title: "Couldn't start run", message: message)
    }

    private func attach(_ mirrored: HKWorkoutSession) {
        log.notice("Connected to the run on the watch")
        session = mirrored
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
            notice = nil   // it would cover the live screen
        case .cue(let text, let id, let basic):
            let confirm = { [weak self] in if let id { self?.reply(.cuePlaying(id: id)) } }
            guard ProgressStore.shared.settings.voiceCues else { confirm(); return }
            if let id, !CueRouting.phoneSpeaks(output: ProgressStore.shared.settings.cueOutput, outputs: speaker.outputs) {
                log.notice("No headphones here, so the watch speaks")
                reply(.cueDeclined(id: id))
                return
            }
            // Without an answer the watch says it itself, so don't start late.
            speaker.say(text, basic: basic ?? false, startWithin: id == nil ? nil : 2, onStart: confirm)
        case .finished(let record):
            ProgressStore.shared.add(record)
            summary = record
            status = nil
            starting = nil
            stopActivityUpdates()
        case .command, .confirmsCues, .cuePlaying, .cueDeclined:
            break
        }
    }

    /// `ended`: the run is over, rather than out of reach. The watch keeps trying to
    /// reconnect, so an older session can go away after a newer one has arrived.
    fileprivate func sessionGone(_ gone: HKWorkoutSession, ended: Bool) {
        guard gone === session else { return }
        stopActivityUpdates()
        session = nil
        status = nil
        if ended { starting = nil }
        speaker.release()
    }
}

extension PhoneWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        if to == .ended || to == .stopped {
            Task { @MainActor in self.sessionGone(s, ended: true) }
        }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap { LiveMessage(data: $0) }
        Task { @MainActor in messages.forEach(self.receive) }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.sessionGone(s, ended: false) }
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

    /// Where a cue would come out now.
    var outputs: [String] { AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue } }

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
