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

    enum Haptic: Sendable { case run, walk, notice, finish }

    struct Cue: Equatable, Sendable {
        let at: Int
        let text: String
        let haptic: Haptic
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

    /// Start offset of the next segment (for "skip").
    func nextSegmentStart(after elapsed: Double) -> Int {
        starts.first { Double($0) > elapsed } ?? total
    }

    private static func buildCues(plan: PlanDay, starts: [Int]) -> [Cue] {
        let segs = plan.segments
        let runCount = segs.filter(\.kind.isRun).count
        var runNumber = 0
        var cues: [Cue] = []

        for (i, seg) in segs.enumerated() {
            let at = starts[i]
            let dur = Format.spoken(seg.seconds)
            switch seg.kind {
            case .warmup:
                cues.append(Cue(at: at, text: "Starting week \(plan.week), day \(plan.day). Warm up with a brisk \(Format.spokenAdjective(seg.seconds)) walk.", haptic: .walk))
            case .run:
                runNumber += 1
                let which = runCount > 1 ? (runNumber == runCount ? " Last run!" : " Run \(runNumber) of \(runCount).") : ""
                cues.append(Cue(at: at, text: "Start running for \(dur).\(which)", haptic: .run))
            case .walk:
                cues.append(Cue(at: at, text: "Walk for \(dur).", haptic: .walk))
            case .cooldown:
                cues.append(Cue(at: at, text: "Great work, that's the last run. Cool down with a \(Format.spokenAdjective(seg.seconds)) walk.", haptic: .walk))
            }

            // In-segment encouragement for longer runs.
            if seg.kind == .run {
                if seg.seconds >= 480 {
                    cues.append(Cue(at: at + seg.seconds / 2, text: "Halfway through this run.", haptic: .notice))
                }
                if seg.seconds >= 180 {
                    cues.append(Cue(at: at + seg.seconds - 60, text: "One minute left.", haptic: .notice))
                }
                if seg.seconds >= 60 {
                    cues.append(Cue(at: at + seg.seconds - 10, text: "Ten seconds.", haptic: .notice))
                }
            } else if i + 1 < segs.count, segs[i + 1].kind == .run, seg.seconds >= 60 {
                cues.append(Cue(at: at + seg.seconds - 10, text: "Get ready to run.", haptic: .notice))
            }
        }
        cues.append(Cue(at: plan.totalSeconds, text: "Workout complete. Nice job!", haptic: .finish))
        return cues.sorted { $0.at < $1.at }
    }
}
