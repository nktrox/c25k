import Foundation

/// Pre-recorded cue audio. Every phrase the app can speak is rendered ahead of time
/// (scripts/make-cues.swift) into Shared/Cues/<key>.m4a with a natural voice, so cues
/// sound the same on the phone and the watch whatever voices those devices have.
/// A phrase without a recording falls back to on-device speech.
enum CueClips {
    /// Spoken outside the plan's timeline.
    static let extras = ["Paused.", "Resuming.", "Workout ended."]

    /// Played by the Play sample button in Settings.
    static let sample = "Get ready to run."

    /// File name for a phrase: lowercase words joined by hyphens.
    /// "Start running for 3 minutes. Run 1 of 2." -> "start-running-for-3-minutes-run-1-of-2"
    /// Every phrase the app can say: the cues of every plan day (with and without
    /// motivation) plus the extras.
    static var allPhrases: Set<String> {
        var out = Set(extras + [sample])
        for day in C25KPlan.days {
            for cue in Timeline(plan: day).cues {
                out.insert(cue.text)
                if let p = cue.plain { out.insert(p) }
            }
        }
        return out
    }

    static func key(_ text: String) -> String {
        text.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .joined(separator: "-")
    }

    static func url(for text: String) -> URL? {
        Bundle.main.url(forResource: key(text), withExtension: "m4a")
    }
}
