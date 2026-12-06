import Foundation

/// What Pip says on screen: a greeting on the home screen, a reaction on the run
/// summary, and a full-screen moment at the program's milestones. Pure functions of
/// the run history, so they're testable and the same on the phone and the watch.
/// (Pip's spoken lines during runs are in Motivation.)
struct PipLine: Equatable, Sendable {
    let mood: PipMood
    let title: String
    let message: String
}

enum PipStory {
    // MARK: Home

    static func greeting(next: PlanDay?, records: [RunRecord], now: Date = .now,
                         calendar: Calendar = .current) -> PipLine {
        guard let next else {
            return PipLine(mood: .cheering, title: "You're a runner!",
                           message: "All 27 runs done. Keep running three times a week and that 5K stays yours.")
        }
        let completed = records.filter(\.completed)
        if completed.isEmpty {
            return PipLine(mood: .happy, title: "Hi, I'm Pip!",
                           message: "I'm your running buddy for the next 9 weeks. Day one is mostly walking, with 1-minute jogs. Let's go together.")
        }
        // When you last ran: only finished runs count. A day marked done by hand is
        // dated when you marked it, not when (or whether) you ran.
        if let last = completed.filter({ $0.source != .manual }).map(\.date).max() {
            if calendar.isDate(last, inSameDayAs: now) {
                return PipLine(mood: .happy, title: "Nice run today!",
                               message: "Rest days are when your legs get stronger. Next up: \(next.title).")
            }
            let daysAway = calendar.dateComponents([.day], from: calendar.startOfDay(for: last),
                                                   to: calendar.startOfDay(for: now)).day ?? 0
            if daysAway >= 7 {
                return PipLine(mood: .encouraging, title: "Welcome back!",
                               message: "It's been \(daysAway) days. No guilt. If \(next.shortTitle) feels hard, it's fine to repeat a day.")
            }
        }
        switch next.id {
        case "w5d3":
            return PipLine(mood: .determined, title: "The big one",
                           message: "Today is 20 minutes of running, no walks. Go slower than you think. I believe in you.")
        case "w9d3":
            return PipLine(mood: .determined, title: "Graduation day",
                           message: "One last run and you've done Couch to 5K. Let's make it a good one.")
        default: break
        }
        if next.day == 1 { return weekIntro[min(max(next.week, 1), weekIntro.count) - 1] }
        let n = completed.count
        let (title, message) = everyday[n % everyday.count]
        return PipLine(mood: .happy, title: title.replacingOccurrences(of: "{day}", with: next.shortTitle), message: message)
    }

    static let weekIntro: [PipLine] = [
        PipLine(mood: .happy, title: "Week 1", message: "1-minute jogs, lots of walking. Let's get those legs moving."),
        PipLine(mood: .happy, title: "Week 2", message: "Runs grow to 90 seconds this week. Tiny step, big deal."),
        PipLine(mood: .determined, title: "Week 3", message: "Today we try 3-minute runs. Slow and steady wins this one."),
        PipLine(mood: .determined, title: "Week 4", message: "5-minute runs this week. You're ready, I promise."),
        PipLine(mood: .determined, title: "Week 5", message: "The big week. It ends with 20 minutes of running. Trust the plan."),
        PipLine(mood: .happy, title: "Week 6", message: "10-minute runs today. Look how far we've come."),
        PipLine(mood: .happy, title: "Week 7", message: "25 minutes, no walking breaks. You're a runner now, really."),
        PipLine(mood: .happy, title: "Week 8", message: "28 minutes a run. That's almost a 5K!"),
        PipLine(mood: .determined, title: "Week 9", message: "Final week! Three 30-minute runs and we graduate."),
    ]

    static let everyday: [(String, String)] = [
        ("Ready for {day}?", "Lace up. I'll be right there with you."),
        ("{day} is up", "Every run makes the next one easier."),
        ("Let's go, {day}!", "Same pace as last time is perfect. No rush."),
    ]

    // MARK: Summary

    static func reaction(to record: RunRecord) -> PipLine {
        guard record.completed, let plan = record.planDay else {
            return PipLine(mood: .encouraging, title: "Every bit counts",
                           message: "You still got out there. We'll try this day again next time.")
        }
        if plan.week == 9 && plan.day == 3 {
            return PipLine(mood: .cheering, title: "You did it!", message: "You finished Couch to 5K. You're a runner!")
        }
        if plan.day == 3 {
            return PipLine(mood: .cheering, title: "Week \(plan.week) done!", message: "Three runs this week. I'm so proud of you.")
        }
        let lines = [("Nice run!", "That's another one in the bag."),
                     ("Great job!", "Your legs get stronger every run."),
                     ("Look at you go!", "One step closer to 5K.")]
        let (title, message) = lines[(plan.week * 3 + plan.day) % lines.count]
        return PipLine(mood: .happy, title: title, message: message)
    }

    // MARK: Milestones

    /// A full-screen celebration the first time one of the program's turning points is
    /// completed; nil for every other run.
    static func milestone(for record: RunRecord, records: [RunRecord]) -> PipLine? {
        guard record.completed,
              !records.contains(where: { $0.id != record.id && $0.dayID == record.dayID && $0.completed && $0.date < record.date })
        else { return nil }
        switch record.dayID {
        case "w1d1": return PipLine(mood: .cheering, title: "First run done!",
                                    message: "You started. That's the hardest step of all.")
        case "w4d1": return PipLine(mood: .cheering, title: "5 minutes non-stop!",
                                    message: "Remember when one minute felt long? Look at you now.")
        case "w5d3": return PipLine(mood: .cheering, title: "20 minutes!",
                                    message: "You just ran 20 minutes without stopping. Seriously impressive.")
        case "w9d3": return PipLine(mood: .cheering, title: "You're a runner!",
                                    message: "9 weeks. 27 runs. You did Couch to 5K. Go tell everyone.")
        default: return nil
        }
    }
}
