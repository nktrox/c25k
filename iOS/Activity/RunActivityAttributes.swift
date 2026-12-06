import ActivityKit
import Foundation

/// The lock-screen / Dynamic Island view of a live run. Compiled into the app and
/// the widget extension.
struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// SegmentKind raw value: warmup, run, walk, cooldown.
        var kind: String
        /// "RUN 3/8", "WALK", "WARM-UP"…
        var title: String
        /// The segment's span, for a self-updating countdown.
        var segmentStart: Date
        var segmentEnd: Date
        var paused: Bool
        /// Seconds left in the segment, shown while paused.
        var remaining: Int
        /// "Next: Walk 1:30", or nil for the last segment.
        var next: String?
        /// When the whole workout ends (while running).
        var workoutEnd: Date
    }

    /// "Week 3 · Day 1"
    var dayTitle: String
}
