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
    private var longFormActive = false
    /// Cues go to the iPhone: the watch only speaks as a fallback, so never switch.
    private var speechOnPhone = false

    init() {
        // Release the session after each prompt so ducked music comes back up.
        audio.onIdle = { [weak self] in
            guard let self, self.route == .prompts else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// `speechOnPhone`: cues are expected to play on the iPhone, so don't take over the
    /// watch's audio with a long-form session (short prompts remain as a fallback).
    func prepare(settings: Settings, speechOnPhone: Bool = false) {
        self.speechOnPhone = speechOnPhone
        voiceEnabled = settings.voiceCues
        hapticsEnabled = settings.haptics
        guard voiceEnabled else { return }
        let session = AVAudioSession.sharedInstance()
        let longForm = !speechOnPhone && CueRouting.startLongForm(
            remembered: UserDefaults.standard.bool(forKey: CueRouting.rememberedKey),
            otherAudioPlaying: session.isOtherAudioPlaying)
        if longForm { useLongForm() } else { usePrompts() }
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

    private func useLongForm(then replay: String? = nil) {
        route = .headphones
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        session.activate(options: []) { [weak self] ok, _ in
            Task { @MainActor in
                guard let self else { return }
                self.longFormActive = ok
                guard ok else { self.usePrompts(); return }   // couldn't reach headphones: as before
                if let replay { self.audio.play(replay) }
            }
        }
    }

    func cue(_ cue: Timeline.Cue) {
        haptic(cue.haptic)
        if voiceEnabled { say(cue.text) }
    }

    func say(_ text: String) {
        guard voiceEnabled else { return }
        guard route == .prompts else { audio.play(text); return }
        let session = AVAudioSession.sharedInstance()
        // Read before our session ducks it.
        let otherAudio = session.isOtherAudioPlaying
        try? session.setActive(true)
        audio.play(text)
        guard !speechOnPhone else { return }
        // Give the route a moment to settle, then check where the cue went.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.route == .prompts else { return }
            let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }
            guard CueRouting.shouldSwitch(outputs: outputs, otherAudioPlaying: otherAudio) else { return }
            UserDefaults.standard.set(true, forKey: CueRouting.rememberedKey)
            self.audio.stop()
            self.useLongForm(then: text)
        }
    }

    func stop() {
        audio.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        longFormActive = false
    }

    func haptic(_ h: Timeline.Haptic) {
        guard hapticsEnabled else { return }
        let device = WKInterfaceDevice.current()
        switch h {
        case .run:
            device.play(.start)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { device.play(.directionUp) }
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
