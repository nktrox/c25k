import Foundation

/// Encouragement spoken at chosen moments of a run: a word for the week during the
/// warm-up, a lift partway through longer runs, praise early in each recovery walk,
/// and a push on the last minute of the day's last run. Each line is a fixed phrase
/// so it can be pre-recorded (see CueClips); Settings › Motivation turns them off.
enum Motivation {
    /// Said 20 s into the warm-up, after the opening cue.
    static func warmup(_ plan: PlanDay) -> String {
        switch plan.id {
        case "w1d1": return "This is your very first run. Every runner starts somewhere, and today is your day."
        case "w5d3": return "Today is your first 20-minute run. Go slower than you think you need to. You can do this."
        case "w9d3": return "This is the last run of the program. Enjoy every minute of it."
        default: return weekly[min(max(plan.week, 1), weekly.count) - 1]
        }
    }

    static let weekly = [
        "Tip: run slowly enough that you could still hold a conversation.",
        "Tip: land softly, with short, quick steps.",
        "Tip: keep your shoulders low and your hands relaxed.",
        "This week the runs get longer. Slow down if you need to, but keep moving.",
        "Week 5 is a big one. Trust the plan. It has got you this far.",
        "Tip: breathe in a steady rhythm, and let your breathing set your pace.",
        "You're running 25 minutes now. Six weeks ago, that seemed impossible.",
        "Tip: look ahead, not at your feet, and run tall.",
        "Final week. You've already done the hard part. Finish strong.",
    ]

    /// Partway through a run of 2½ to 10 minutes, rotated by run number.
    static let midRun = [
        "You're doing great. Keep it steady.",
        "Relax your shoulders and breathe easy.",
        "Strong and steady. You've got this.",
        "Easy pace. There's no rush.",
        "Stay tall and keep your steps light.",
    ]

    /// Every 5 minutes in a long run.
    static func minutesDone(_ minutes: Int) -> String {
        let lift = [5: "You're doing great.", 10: "Stay relaxed and keep it steady.",
                    15: "Strong and steady.", 20: "You're stronger than you think.",
                    25: "Nearly there. Keep going."][minutes] ?? "Keep going."
        return "\(minutes) minutes done. \(lift)"
    }

    /// 15 s into a recovery walk, rotated by the run just finished.
    static let recovery = [
        "Nice work. Catch your breath.",
        "Well done. Let your breathing settle.",
        "Great effort. Enjoy the walk.",
        "That's another one done.",
    ]

    static let halfwayThroughRuns = "That's half of today's runs done."
    static let lastMinuteOfDay = "One minute left. Finish strong!"

    /// Replaces the plain finish cue at the end of a week and of the program.
    static func finish(_ plan: PlanDay) -> String? {
        if plan.week == 9 && plan.day == 3 { return "Workout complete. You've finished Couch to 5K. You're a runner!" }
        if plan.day == 3 { return "Workout complete. That's week \(plan.week) done!" }
        return nil
    }
}
