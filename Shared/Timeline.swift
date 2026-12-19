import Foundation

/// Pure timing logic for one plan day: where are we at a given active-elapsed time,
/// and which spoken/haptic cues should have fired by then. No clocks, no I/O — testable.
struct Timeline: Sendable {
    let plan: PlanDay
    let starts: [Int]          // start offset (s) of each segment
    let cues: [Cue]            // sorted by `at`

    struct Position: Equatable, Sendable {
        let index: Int
        let segment: Segment
        let segmentElapsed: Double
        let segmentRemaining: Double
        let totalRemaining: Double
        var progress: Double { segment.seconds == 0 ? 1 : segmentElapsed / Double(segment.seconds) }
    }

    enum Haptic: Sendable { case run, walk, notice, finish, none }

    struct Cue: Equatable, Sendable {
        let at: Int
        let text: String
        let haptic: Haptic
        /// Encouragement (Motivation) rather than an instruction; off with Settings › Motivation.
        var motivational = false
        /// For a motivational cue that replaces an instruction: what to say instead when
        /// motivation is off.
        var plain: String?
        /// When to warm up, run, walk or cool down, or that the workout is complete: the
        /// only cues spoken with Voice cues › Reduced.
        var basic = false

        /// The phrase to speak with the given settings, or nil for none. Reduced speaks only
        /// basic cues, in their plain form.
        func spoken(_ voice: VoiceCues = .on, motivation: Bool) -> String? {
            switch voice {
            case .off: nil
            case .reduced: basic ? (motivational ? plain : text) : nil
            case .on: motivational && !motivation ? plain : text
            }
        }
    }

    init(plan: PlanDay) {
        self.plan = plan
        var acc = 0
        var starts: [Int] = []
        for s in plan.segments { starts.append(acc); acc += s.seconds }
        self.starts = starts
        self.cues = Timeline.buildCues(plan: plan, starts: starts)
    }

    var total: Int { plan.totalSeconds }

    func isFinished(at elapsed: Double) -> Bool { elapsed >= Double(total) }

    func position(at elapsed: Double) -> Position {
        let e = min(max(0, elapsed), Double(total))
        var idx = starts.lastIndex { Double($0) <= e } ?? 0
        if e >= Double(total) { idx = plan.segments.count - 1 }
        let seg = plan.segments[idx]
        let into = min(e - Double(starts[idx]), Double(seg.seconds))
        return Position(index: idx, segment: seg, segmentElapsed: into,
                        segmentRemaining: Double(seg.seconds) - into,
                        totalRemaining: Double(total) - e)
    }

    /// Cues with `at` in (from, to]. Use `from = -1` to include the opening cue.
    func cues(after from: Double, through to: Double) -> [Cue] {
        cues.filter { Double($0.at) > from && Double($0.at) <= to }
    }

    /// "3 of 8" for the run at segment `index`, or nil if it isn't a run.
    func runNumber(at index: Int) -> (number: Int, of: Int)? {
        guard plan.segments.indices.contains(index), plan.segments[index].kind.isRun else { return nil }
        let runs = plan.segments.indices.filter { plan.segments[$0].kind.isRun }
        return (runs.firstIndex(of: index)! + 1, runs.count)
    }

    /// Start offset of the next segment (for "skip").
    func nextSegmentStart(after elapsed: Double) -> Int {
        starts.first { Double($0) > elapsed } ?? total
    }

    private static func buildCues(plan: PlanDay, starts: [Int]) -> [Cue] {
        let segs = plan.segments
        let runCount = segs.filter(\.kind.isRun).count
        var runNumber = 0
        var cues: [Cue] = []
        func cheer(_ at: Int, _ text: String) { cues.append(Cue(at: at, text: text, haptic: .none, motivational: true)) }

        for (i, seg) in segs.enumerated() {
            let at = starts[i]
            let dur = Format.spoken(seg.seconds)
            switch seg.kind {
            case .warmup:
                cues.append(Cue(at: at, text: "Starting week \(plan.week), day \(plan.day). Warm up with a brisk \(Format.spokenAdjective(seg.seconds)) walk.", haptic: .walk, basic: true))
                if seg.seconds >= 60 { cheer(at + 20, Motivation.warmup(plan)) }
            case .run:
                runNumber += 1
                let which = runCount > 1 ? (runNumber == runCount ? " Last run!" : " Run \(runNumber) of \(runCount).") : ""
                cues.append(Cue(at: at, text: "Start running for \(dur).\(which)", haptic: .run, basic: true))
            case .walk:
                cues.append(Cue(at: at, text: "Walk for \(dur).", haptic: .walk, basic: true))
                if seg.seconds >= 60, runNumber > 0 {
                    let halfway = runCount >= 4 && runNumber == runCount / 2
                    cheer(at + 15, halfway ? Motivation.halfwayThroughRuns
                                           : Motivation.recovery[(runNumber - 1) % Motivation.recovery.count])
                }
            case .cooldown:
                cues.append(Cue(at: at, text: "Great work, that's the last run. Cool down with a \(Format.spokenAdjective(seg.seconds)) walk.", haptic: .walk, basic: true))
            }

            // In-segment cues for longer runs.
            if seg.kind == .run {
                let len = seg.seconds, half = len / 2
                if len >= 480 {
                    cues.append(Cue(at: at + half, text: "Halfway through this run.", haptic: .notice))
                }
                if len >= 600 {
                    // Every 5 minutes, clear of the halfway cue and the final stretch.
                    for m in stride(from: 300, to: len - 120, by: 300) where abs(m - half) > 60 {
                        cheer(at + m, Motivation.minutesDone(m / 60))
                    }
                } else if len >= 480 {
                    cheer(at + len / 4, Motivation.midRun[(runNumber - 1) % Motivation.midRun.count])
                } else if len >= 150 {
                    cheer(at + len * 2 / 5, Motivation.midRun[(runNumber - 1) % Motivation.midRun.count])
                }
                if len >= 180 {
                    if runNumber == runCount {
                        cues.append(Cue(at: at + len - 60, text: Motivation.lastMinuteOfDay, haptic: .notice,
                                        motivational: true, plain: "One minute left."))
                    } else {
                        cues.append(Cue(at: at + len - 60, text: "One minute left.", haptic: .notice))
                    }
                }
                if len >= 60 {
                    cues.append(Cue(at: at + len - 10, text: "Ten seconds.", haptic: .notice))
                }
            } else if i + 1 < segs.count, segs[i + 1].kind == .run, seg.seconds >= 60 {
                cues.append(Cue(at: at + seg.seconds - 10, text: "Get ready to run.", haptic: .notice))
            }
        }
        let done = "Workout complete. Nice job!"
        if let special = Motivation.finish(plan) {
            cues.append(Cue(at: plan.totalSeconds, text: special, haptic: .finish, motivational: true, plain: done, basic: true))
        } else {
            cues.append(Cue(at: plan.totalSeconds, text: done, haptic: .finish, basic: true))
        }
        return cues.sorted { $0.at < $1.at }
    }
}
