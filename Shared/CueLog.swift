import Foundation
import os

/// A short on-device record of what happened to each cue: when it was due, whether it
/// played, and what got in the way. Shown on the watch in Settings › Cue log, so a cue
/// that went missing on a run can be explained. Never leaves the device.
@MainActor
enum CueLog {
    private static let key = "cueLog.v1"
    private static let limit = 300
    private static let logger = Logger(subsystem: "Hello5K", category: "cues")

    /// Oldest first.
    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ event: String, at date: Date = .now) {
        logger.notice("\(event, privacy: .public)")
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        UserDefaults.standard.set(Array((lines + ["\(time) \(event)"]).suffix(limit)), forKey: key)
    }

    /// Marks where a run begins.
    static func startRun(_ title: String, at date: Date = .now) {
        add("— \(title), \(date.formatted(date: .abbreviated, time: .omitted)) —", at: date)
    }
}
