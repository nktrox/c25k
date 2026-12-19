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
    /// Device-only memory: this watch needed the switch before.
    static let rememberedKey = "cuesNeedLongFormAudio"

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
