import Foundation

enum SegmentKind: String, Codable, Sendable {
    case warmup, run, walk, cooldown

    var isRun: Bool { self == .run }

    var title: String {
        switch self {
        case .warmup: "Warm-up walk"
        case .run: "Run"
        case .walk: "Walk"
        case .cooldown: "Cool-down walk"
        }
    }
}

struct Segment: Codable, Hashable, Sendable {
    let kind: SegmentKind
    let seconds: Int
}

struct PlanDay: Identifiable, Codable, Hashable, Sendable {
    let week: Int
    let day: Int
    let segments: [Segment]

    var id: String { "w\(week)d\(day)" }
    var title: String { "Week \(week) · Day \(day)" }
    var shortTitle: String { "W\(week) D\(day)" }
    /// "Week 3, Day 2", for VoiceOver.
    var spokenTitle: String { "Week \(week), Day \(day)" }
    var totalSeconds: Int { segments.reduce(0) { $0 + $1.seconds } }
    var runSeconds: Int { segments.filter(\.kind.isRun).reduce(0) { $0 + $1.seconds } }

    /// Main set without warm-up / cool-down.
    var mainSet: [Segment] { segments.filter { $0.kind == .run || $0.kind == .walk } }

    /// One short line about the day's runs; the segment bar and the day screen give the rest.
    /// A single run-and-walk pair repeated: "8 × (Run 1:00 · Walk 1:30)". One run:
    /// "Run 20:00". Otherwise the run lengths: "Runs of 3, 5, 3 and 5 min".
    var summary: String {
        let main = mainSet
        let runs = main.filter(\.kind.isRun)
        if runs.count == 1 { return "Run \(Format.clock(runs[0].seconds))" }
        if main.count >= 4, main.count % 2 == 0,
           (0..<main.count / 2).allSatisfy({ main[$0 * 2] == main[0] && main[$0 * 2 + 1] == main[1] }) {
            return "\(main.count / 2) × (Run \(Format.clock(main[0].seconds)) · Walk \(Format.clock(main[1].seconds)))"
        }
        return unevenRuns
    }

    /// The day's runs in plain words, for under its title on the iPhone: "6 runs of 1½ min",
    /// "1 run of 20 min", or each length where they differ: "Runs of 3, 5, 3 and 5 min".
    var runLengths: String {
        let runs = segments.filter(\.kind.isRun)
        guard let first = runs.first, runs.allSatisfy({ $0 == first }) else { return unevenRuns }
        return "\(runs.count) \(runs.count == 1 ? "run" : "runs") of \(Format.minutes(first.seconds)) min"
    }

    private var unevenRuns: String {
        let lengths = segments.filter(\.kind.isRun).map { Format.minutes($0.seconds) }
        let joined = lengths.count > 1 ? lengths.dropLast().joined(separator: ", ") + " and " + lengths.last! : lengths.joined()
        return "Runs of \(joined) min"
    }
}

/// The classic 9-week Couch to 5K program, 3 runs per week, each with a
/// 5-minute warm-up walk and 5-minute cool-down walk.
enum C25KPlan {
    static let warmupSeconds = 300
    static let cooldownSeconds = 300

    static let days: [PlanDay] = {
        var out: [PlanDay] = []
        for week in 1...9 {
            for day in 1...3 {
                out.append(PlanDay(week: week, day: day,
                                   segments: [Segment(kind: .warmup, seconds: warmupSeconds)]
                                       + mainSet(week: week, day: day)
                                       + [Segment(kind: .cooldown, seconds: cooldownSeconds)]))
            }
        }
        return out
    }()

    static func day(id: String) -> PlanDay? { days.first { $0.id == id } }

    /// The day after the furthest one done, so skipping ahead moves "next" along with it.
    /// Days skipped on the way stay not done and can still be run from the plan. Nil once
    /// the last day is done.
    static func next(isDone: (PlanDay) -> Bool) -> PlanDay? {
        guard let furthest = days.lastIndex(where: isDone) else { return days.first }
        return furthest + 1 < days.count ? days[furthest + 1] : nil
    }

    /// The week the plan is in: the next day's, or the last week once it's finished.
    static func currentWeek(next: PlanDay?) -> Int { next?.week ?? 9 }

    private static func r(_ minutes: Double) -> Segment { Segment(kind: .run, seconds: Int(minutes * 60)) }
    private static func w(_ minutes: Double) -> Segment { Segment(kind: .walk, seconds: Int(minutes * 60)) }
    private static func repeated(_ unit: [Segment], _ n: Int) -> [Segment] { (0..<n).flatMap { _ in unit } }

    private static func mainSet(week: Int, day: Int) -> [Segment] {
        switch (week, day) {
        case (1, _): repeated([r(1), w(1.5)], 8)
        case (2, _): repeated([r(1.5), w(2)], 6)
        case (3, _): repeated([r(1.5), w(1.5), r(3), w(3)], 2)
        case (4, _): [r(3), w(1.5), r(5), w(2.5), r(3), w(1.5), r(5)]
        case (5, 1): [r(5), w(3), r(5), w(3), r(5)]
        case (5, 2): [r(8), w(5), r(8)]
        case (5, 3): [r(20)]
        case (6, 1): [r(5), w(3), r(8), w(3), r(5)]
        case (6, 2): [r(10), w(3), r(10)]
        case (6, 3): [r(22)]
        case (7, _): [r(25)]
        case (8, _): [r(28)]
        default: [r(30)]
        }
    }
}

enum Format {
    /// 90 -> "1:30", 3725 -> "1:02:05"
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Spoken duration: 90 -> "1 and a half minutes", 60 -> "1 minute", 45 -> "45 seconds"
    static func spoken(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) seconds" }
        let mins = seconds / 60, rem = seconds % 60
        let m = mins == 1 ? "1 minute" : "\(mins) minutes"
        switch rem {
        case 0: return m
        case 30: return mins == 1 ? "1 and a half minutes" : "\(mins) and a half minutes"
        default: return "\(m) \(rem) seconds"
        }
    }

    /// For use before a noun: "5-minute walk".
    static func spokenAdjective(_ seconds: Int) -> String {
        seconds % 60 == 0 && seconds >= 60 ? "\(seconds / 60)-minute" : spoken(seconds)
    }

    /// Pace from seconds per metre: "9'45\"" per km or per mile; "--" when unknown.
    static func pace(_ secondsPerMeter: Double?, metric: Bool) -> String {
        guard let spm = secondsPerMeter, spm.isFinite, spm > 0 else { return "--" }
        let s = Int((spm * (metric ? 1000 : 1609.344)).rounded())
        guard s < 60 * 60 else { return "--" }
        return String(format: "%d'%02d\"", s / 60, s % 60)
    }

    static func paceUnit(metric: Bool) -> String { metric ? "/km" : "/mi" }

    /// Whole or half minutes, compact: 180 -> "3", 90 -> "1½".
    static func minutes(_ seconds: Int) -> String {
        let whole = seconds / 60
        switch seconds % 60 {
        case 0: return "\(whole)"
        case 30: return whole == 0 ? "½" : "\(whole)½"
        default: return clock(seconds)
        }
    }

    static func distance(_ meters: Double, metric: Bool) -> String {
        "\(distanceValue(meters, metric: metric)) \(distanceUnit(metric: metric))"
    }

    static func distanceValue(_ meters: Double, metric: Bool) -> String {
        String(format: "%.2f", metric ? meters / 1000 : meters / 1609.344)
    }

    static func distanceUnit(metric: Bool) -> String { metric ? "km" : "mi" }

    /// "Version 1.1 (42)": the version and build number, as TestFlight shows them.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }
}
