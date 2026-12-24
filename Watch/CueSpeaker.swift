import AVFoundation
import WatchKit

/// Speaks interval cues and plays haptics.
///
/// Two audio strategies, chosen automatically (see CueRouting):
///  • .prompts    — .voicePrompt mode + duckOthers; music keeps playing, lowered while the
///                  cue speaks. Session is activated per cue. The default.
///  • .headphones — .longFormAudio policy, activated once; reliably routes to Bluetooth,
///                  but pauses other audio for the rest of the run. Used when a cue went to
///                  the watch speaker with headphones connected.
@MainActor
final class CueSpeaker {
    private let audio = CueAudio()
    private var route: AudioRoute = .prompts
    private var voiceEnabled = true
    private var hapticsEnabled = true
    /// Cues go to the iPhone: the watch only speaks as a fallback, so never switch.
    private var speechOnPhone = false
    /// Other audio was playing as the current cue began (read before our session ducks it).
    private var otherAudio = false
    /// Long-form audio let the current cue down, so don't go back to it for this one.
    private var longFormFailed = false
    private var delivery: CueDelivery!
    private var closing: Task<Void, Never>?
    /// Half-seconds without a cue while closing.
    private var quiet = 0

    init() {
        // Release the session after each prompt so ducked music comes back up.
        audio.onIdle = { [weak self] in
            guard let self, self.route == .prompts else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        let audio = audio
        delivery = CueDelivery(output: .init(
            activate: { [weak self] in try await self?.activate(attempt: $0) },
            play: { audio.play($0) },
            isPlaying: { audio.isPlaying },
            completed: { audio.completed },
            stop: { audio.stop() },
            rerouted: { [weak self] in await self?.reroute() ?? false },
            release: { audio.onIdle?() }))
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                               queue: .main) { note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in CueLog.add(began ? "Audio interrupted" : "Audio interruption over") }
        }
    }

    /// Music or other audio from another app is playing on this watch.
    var musicPlaying: Bool { AVAudioSession.sharedInstance().isOtherAudioPlaying }

    /// `speechOnPhone`: cues are expected to play on the iPhone, so don't take over the
    /// watch's audio with a long-form session (short prompts remain as a fallback).
    func prepare(settings: Settings, speechOnPhone: Bool = false) {
        closing?.cancel()
        self.speechOnPhone = speechOnPhone
        voiceEnabled = settings.voiceCues
        hapticsEnabled = settings.haptics
        guard voiceEnabled else { return }
        let session = AVAudioSession.sharedInstance()
        let longForm = !speechOnPhone && CueRouting.startLongForm(
            remembered: UserDefaults.standard.bool(forKey: CueRouting.rememberedKey),
            otherAudioPlaying: session.isOtherAudioPlaying)
        // Starting headphones can take a while; a cue due meanwhile sorts itself out.
        if longForm { Task { await useLongForm(timeout: 30) } } else { usePrompts() }
    }

    private func usePrompts() {
        route = .prompts
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt,
                                    options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        } catch {
            // Some watchOS versions reject mixing options; fall back to plain playback.
            try? session.setCategory(.playback, mode: .voicePrompt)
        }
    }

    /// Moves to long-form audio, or back to prompts if the headphones can't be reached.
    @discardableResult
    private func useLongForm(timeout: TimeInterval) async -> Bool {
        route = .headphones
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        let ok = await activateLongForm(timeout: timeout)
        CueLog.add(ok ? "Using headphones mode" : "Headphones mode unavailable")
        if !ok, route == .headphones {
            longFormFailed = true
            usePrompts()
        }
        return ok
    }

    /// watchOS may show its "connect headphones" picker here, so don't wait for ever.
    private func activateLongForm(timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            AVAudioSession.sharedInstance().activate(options: []) { ok, _ in
                Task { @MainActor in answer.give(ok) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                answer.give(false)
            }
        }
    }

    // MARK: Speaking

    /// `basic`: when to run or walk, which is worth repeating for longer if it can't be heard.
    func say(_ text: String, basic: Bool = false) {
        guard voiceEnabled else { return }
        longFormFailed = false
        delivery.say(text, window: CueDelivery.window(basic: basic))
    }

    private func activate(attempt: Int) async throws {
        let session = AVAudioSession.sharedInstance()
        if route == .headphones {
            // Activated already, at the start of the run or by `reroute`. If the cue didn't
            // play, something took the session: ask for it back, then settle for prompts.
            if attempt == 1 { return }
            if attempt == 2, await activateLongForm(timeout: 3) { return }
            CueLog.add("Leaving headphones mode")
            longFormFailed = true
            try? session.setActive(false)
            usePrompts()
        }
        if attempt == 1 { otherAudio = session.isOtherAudioPlaying }
        try session.setActive(true)
    }

    /// Once a cue has started and the route has settled: if it went to the speaker with
    /// headphones connected, switches to long-form audio to say it again.
    private func reroute() async -> Bool {
        guard !speechOnPhone, !longFormFailed, route == .prompts else { return false }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }
        guard CueRouting.shouldSwitch(outputs: outputs, otherAudioPlaying: otherAudio) else { return false }
        UserDefaults.standard.set(true, forKey: CueRouting.rememberedKey)
        audio.stop()
        await useLongForm(timeout: 10)
        return true
    }

    func stop() {
        closing?.cancel()
        delivery.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Lets the final phrase finish, then releases audio.
    func stopWhenDone() {
        closing?.cancel()
        quiet = 0
        closing = Task { [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(0.5))
                guard let self, !Task.isCancelled else { return }
                // The phone may yet hand its last cue back, so wait at least 4 s.
                self.quiet = self.delivery.isBusy ? 0 : self.quiet + 1
                if self.quiet >= 8 { break }
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func haptic(_ h: Timeline.Haptic) {
        guard hapticsEnabled else { return }
        let device = WKInterfaceDevice.current()
        switch h {
        case .run:
            // Longer than any other tap, so it stands out among notifications.
            device.play(.start)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { device.play(.directionUp) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { device.play(.directionUp) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { device.play(.start) }
        case .walk:
            device.play(.stop)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { device.play(.directionDown) }
        case .notice: device.play(.notification)
        case .finish: device.play(.success)
        case .none: break
        }
    }

    /// One tap of a countdown (3-2-1 before the run, and the last seconds of a segment).
    func countdownTick() {
        guard hapticsEnabled else { return }
        WKInterfaceDevice.current().play(.click)
    }
}

/// Passes on whichever answer comes first, and only that one.
@MainActor
private final class FirstAnswer {
    private var continuation: CheckedContinuation<Bool, Never>?
    nonisolated init(_ c: CheckedContinuation<Bool, Never>) { continuation = c }
    func give(_ ok: Bool) {
        continuation?.resume(returning: ok)
        continuation = nil
    }
}
