import Foundation

/// Pip's encouragement, spoken at chosen moments of a run: a word for the week during the
/// warm-up, a lift partway through longer runs, praise early in each recovery walk,
/// and a push on the last minute of the day's last run. Each line is a fixed phrase
/// so it can be pre-recorded (see CueClips); Settings › Motivation turns them off.
enum Motivation {
    /// Said 20 s into the warm-up, after the opening cue.
    static func warmup(_ plan: PlanDay) -> String {
        switch plan.id {
        case "w1d1": return "Hi, I'm Pip, your running buddy. This is our very first run. Every runner starts somewhere, and today is our day."
        case "w5d3": return "Big day! Our first 20-minute run. Go slower than you think you need to. I believe in you."
        case "w9d3": return "This is the last run of the program! Let's enjoy every single minute."
        default: return weekly[min(max(plan.week, 1), weekly.count) - 1]
        }
    }

    static let weekly = [
        "Pip's tip: run slowly enough to chat. If you can't talk, slow down.",
        "Pip's tip: short, quick, soft steps. Like you're running on bubble wrap.",
        "Pip's tip: drop your shoulders and keep your hands loose. No fists!",
        "The runs get longer this week. Slow is fine. Just keep those legs moving.",
        "Week 5 is a big one. Trust the plan. It got us this far.",
        "Pip's tip: breathe in a steady rhythm, and let your breathing set your pace.",
        "We're running 25 minutes now. Remember when one minute felt hard?",
        "Pip's tip: eyes up, chin level, and run tall.",
        "Final week! The hard part is behind us. Let's finish strong.",
    ]

    /// Partway through a run of 2½ to 10 minutes, rotated by run number.
    static let midRun = [
        "Looking good! Keep it steady.",
        "Shoulders down. Breathe easy.",
        "Strong and steady. We've got this.",
        "Nice and easy. There's no rush.",
        "Run tall, light feet.",
    ]

    /// Every 5 minutes in a long run.
    static func minutesDone(_ minutes: Int) -> String {
        let lift = [5: "Looking great.", 10: "Stay relaxed and keep it steady.",
                    15: "Strong and steady.", 20: "You're stronger than you think.",
                    25: "Nearly there. Keep going!"][minutes] ?? "Keep going."
        return "\(minutes) minutes done. \(lift)"
    }

    /// 15 s into a recovery walk, rotated by the run just finished.
    static let recovery = [
        "Nice one! Catch your breath.",
        "Well done. Let your breathing settle.",
        "Great effort. Enjoy the walk.",
        "Boom. Another one done.",
    ]

    static let halfwayThroughRuns = "Halfway through today's runs. High five!"
    static let lastMinuteOfDay = "One minute left. Finish strong!"

    /// Replaces the plain finish cue at the end of a week and of the program.
    static func finish(_ plan: PlanDay) -> String? {
        if plan.week == 9 && plan.day == 3 { return "Workout complete. You did it! You finished Couch to 5K. You're a runner!" }
        if plan.day == 3 { return "Workout complete. That's week \(plan.week) done. I'm so proud of you!" }
        return nil
    }
}
