import AVFoundation
import HealthKit
import Observation
import WatchConnectivity

/// iPhone side of a live run. The watch runs the workout; this starts it remotely,
/// receives the mirrored session (status, cues, final record) and sends controls back.
@MainActor
@Observable
final class PhoneWorkout: NSObject {
    static let shared = PhoneWorkout()

    private(set) var starting: PlanDay?
    private(set) var status: LiveStatus?
    private(set) var summary: RunRecord?
    var errorMessage: String?

    var isPresenting: Bool { starting != nil || status != nil || summary != nil }

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private let speaker = PhoneSpeaker()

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
        let types: Set<HKSampleType> = [HKQuantityType.workoutType()]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
                                       HKQuantityType.workoutType()]
        try? await health.requestAuthorization(toShare: types, read: read)
    }

    /// Launch the watch app into a running workout for `day`.
    func start(_ day: PlanDay) async {
        guard starting == nil, status == nil else { return }
        errorMessage = nil
        summary = nil
        starting = day

        guard WCSession.isSupported(), WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else {
            fail("Install C25K on your Apple Watch first.")
            return
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor
        do {
            try await health.startWatchApp(toHandle: config)
        } catch {
            fail("Couldn't open C25K on your watch. Make sure it's unlocked and on your wrist.")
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
        guard let id = UserDefaults.standard.string(forKey: "demoLive"), C25KPlan.day(id: id) != nil else { return }
        status = LiveStatus(dayID: id, paused: false, accumulated: 330, resumedAt: .now,
                            heartRate: 152, distance: 820)
    }
    #endif

    func send(_ command: RemoteCommand) {
        guard let session else { return }
        let data = LiveMessage.command(command).data
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    func dismiss() {
        summary = nil
        starting = nil
        status = nil
    }

    private func fail(_ message: String) {
        starting = nil
        errorMessage = message
    }

    private func attach(_ mirrored: HKWorkoutSession) {
        session = mirrored
        mirrored.delegate = self
        speaker.activate()
    }

    fileprivate func receive(_ message: LiveMessage) {
        switch message {
        case .status(let s):
            status = s
            starting = nil
        case .cue(let text):
            if ProgressStore.shared.settings.voiceCues { speaker.say(text) }
        case .finished(let record):
            ProgressStore.shared.add(record)
            summary = record
            status = nil
            starting = nil
        case .command:
            break
        }
    }

    fileprivate func sessionEnded() {
        session = nil
        status = nil
        starting = nil
        speaker.deactivate()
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
final class PhoneSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func activate() {
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    func say(_ text: String) {
        try? AVAudioSession.sharedInstance().setActive(true)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        synth.speak(u)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            if !self.synth.isSpeaking { self.deactivate() }
        }
    }
}
