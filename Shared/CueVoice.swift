import AVFoundation
import Observation

/// Plays a cue: its pre-recorded clip if there is one (see CueClips), otherwise
/// on-device speech with the best voice installed. Used on both phone and watch;
/// the owner sets up the audio session and is told when playback goes idle.
@MainActor
final class CueAudio: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?

    /// Called when nothing is playing any more (to release the audio session).
    var onIdle: (() -> Void)?

    var isPlaying: Bool { synth.isSpeaking || (player?.isPlaying ?? false) }

    override init() {
        super.init()
        synth.delegate = self
    }

    /// What was last played got to its end, rather than failing or being cut off.
    private(set) var completed = false

    /// A new cue replaces any that is still playing; the latest one is the one that matters.
    /// False if it couldn't start.
    @discardableResult
    func play(_ text: String) -> Bool {
        completed = false
        player?.stop()
        synth.stopSpeaking(at: .immediate)
        if let url = CueClips.url(for: text), let p = try? AVAudioPlayer(contentsOf: url) {
            player = p
            p.delegate = self
            return p.play()
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = CueVoice.best()
        u.prefersAssistiveTechnologySettings = false
        utterance = u
        synth.speak(u)
        return true
    }

    func stop() {
        player?.stop()
        synth.stopSpeaking(at: .word)
    }

    private func finished() {
        if !isPlaying { onIdle?() }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        Task { @MainActor in
            if let u = self.utterance, ObjectIdentifier(u) == id { self.completed = true }
            self.finished()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(p)
        Task { @MainActor in
            if flag, let p = self.player, ObjectIdentifier(p) == id { self.completed = true }
            self.finished()
        }
    }
}

/// Fallback voice for a phrase without a recording. The system default is the small
/// "compact" voice, which sounds robotic; this prefers Premium, then Enhanced.
enum CueVoice {
    static func best() -> AVSpeechSynthesisVoice? {
        let current = AVSpeechSynthesisVoice.currentLanguageCode()   // e.g. "en-US"
        let base = current.split(separator: "-").first.map(String.init) ?? current
        let natural = AVSpeechSynthesisVoice.speechVoices()
            .filter { v in
                v.language.hasPrefix(base)
                    && !v.voiceTraits.contains(.isNoveltyVoice)
                    && !v.voiceTraits.contains(.isPersonalVoice)
                    && !v.identifier.contains("eloquence")
                    && !v.identifier.contains("speech.synthesis.voice")
                    && !v.identifier.contains("super-compact")
            }
            .sorted { a, b in
                if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
                return (a.language == current) && (b.language != current)
            }
        return natural.first ?? AVSpeechSynthesisVoice(language: current)
    }
}

/// Plays the sample cue from Settings.
@MainActor @Observable
final class VoicePreview {
    static let shared = VoicePreview()
    @ObservationIgnored private let audio = CueAudio()
    /// The sample is playing, so Settings can offer to stop it.
    private(set) var isPlaying = false

    private init() {
        audio.onIdle = { [weak self] in
            self?.isPlaying = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func play() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        try? session.setActive(true)
        isPlaying = true
        audio.play(CueClips.sample)
    }

    /// Plays the sample, or stops it if it's already playing.
    func toggle() {
        guard isPlaying else { play(); return }
        // Stopping doesn't report "finished", so release the session here.
        audio.stop()
        isPlaying = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
