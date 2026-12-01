import AVFoundation
import WatchKit

/// Speaks interval cues and plays haptics.
///
/// Two audio strategies (Settings › Audio), because watchOS routing of short
/// speech to Bluetooth headphones varies by OS version — try both on your Ultra:
///  • .prompts    — .voicePrompt mode + duckOthers; music from the Music app keeps
///                  playing, lowered while the cue speaks. Session is activated per cue.
///  • .headphones — .longFormAudio policy, activated once at workout start; reliably
///                  routes to Bluetooth, but pauses other audio for the whole run.
@MainActor
final class CueSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var route: AudioRoute = .prompts
    private var voiceEnabled = true
    private var hapticsEnabled = true
    private var longFormActive = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// `speechOnPhone`: cues are expected to play on the iPhone, so don't take over the
    /// watch's audio with a long-form session (short prompts remain as a fallback).
    func prepare(settings: Settings, speechOnPhone: Bool = false) {
        route = speechOnPhone ? .prompts : settings.audioRoute
        voiceEnabled = settings.voiceCues
        hapticsEnabled = settings.haptics
        guard voiceEnabled else { return }
        let session = AVAudioSession.sharedInstance()
        switch route {
        case .prompts:
            do {
                try session.setCategory(.playback, mode: .voicePrompt,
                                        options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            } catch {
                // Some watchOS versions reject mixing options; fall back to plain playback.
                try? session.setCategory(.playback, mode: .voicePrompt)
            }
        case .headphones:
            try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            session.activate(options: []) { [weak self] ok, _ in
                Task { @MainActor in self?.longFormActive = ok }
            }
        }
    }

    func cue(_ cue: Timeline.Cue) {
        haptic(cue.haptic)
        if voiceEnabled { say(cue.text) }
    }

    func say(_ text: String) {
        guard voiceEnabled else { return }
        if route == .prompts {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        u.volume = 1
        u.prefersAssistiveTechnologySettings = false
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .word)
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
        }
    }

    // Release the session after each prompt so ducked music comes back up.
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.route == .prompts, !self.synth.isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
