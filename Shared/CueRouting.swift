import Foundation

/// When the watch should stop using short, music-ducking prompts and send cues through a
/// long-form audio session instead. Some watchOS versions play short prompts out of the
/// watch speaker even with Bluetooth headphones connected; a long-form session reliably
/// reaches the headphones, but pauses other audio for the rest of the run.
///
/// watchOS can't list connected headphones while an app plays audio, so the sign used is
/// music: on the watch it only plays through Bluetooth headphones. When unsure, stay with
/// prompts, which is what the old "Duck music" setting did.
enum CueRouting {
    /// The output port name of the watch speaker (AVAudioSession.Port.builtInSpeaker).
    static let speaker = "Speaker"
    /// The iPhone's earpiece (AVAudioSession.Port.builtInReceiver).
    static let receiver = "Receiver"
    /// Device-only memory: this watch needed the switch before.
    static let rememberedKey = "cuesNeedLongFormAudio"

    /// Seconds of other audio before it counts as music.
    static let musicAfter = 1.5

    /// Whether the iPhone should speak the cues of a run on the watch. Left to choose, that's
    /// the device the run was started on, unless music is playing on the watch: then the
    /// headphones are connected there, and that's where the cues belong.
    static func speakOnPhone(output: CueOutput, startedFromPhone: Bool, musicOnWatch: Bool) -> Bool {
        switch output {
        case .phone: true
        case .watch: false
        case .auto: startedFromPhone && !musicOnWatch
        }
    }

    /// On the iPhone: whether to speak a cue the watch has sent. Left to choose, only into
    /// headphones (or a car, or a speaker someone has connected): with none, they may well
    /// be on the watch, and a phone in a pocket is no place for a cue.
    static func phoneSpeaks(output: CueOutput, outputs: [String]) -> Bool {
        output != .auto || outputs.isEmpty || !outputs.allSatisfy { $0 == speaker || $0 == receiver }
    }

    /// After a cue starts: it went to the speaker, and other audio was playing when it did.
    static func shouldSwitch(outputs: [String], otherAudioPlaying: Bool) -> Bool {
        !outputs.isEmpty && outputs.allSatisfy { $0 == speaker } && otherAudioPlaying
    }

    /// At the start of a run: begin with long-form audio only where it was needed before,
    /// and only with music playing now (so headphones are connected and no "connect
    /// headphones" picker appears).
    static func startLongForm(remembered: Bool, otherAudioPlaying: Bool) -> Bool {
        remembered && otherAudioPlaying
    }
}
