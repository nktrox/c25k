import Foundation

/// The timing side of a live run, shared by the watch and the iPhone: active time
/// across pauses, which cue is due, the last-5-seconds countdown taps, rolling pace
/// and each segment's time and distance. No clocks or I/O of its own (dates are passed
/// in), so it is testable.
struct RunClock: Sendable {
    struct Mark: Codable, Sendable, Equatable {
        let index: Int
        let elapsed: Double
        let distance: Double
    }

    /// What a tick asks the owner to do.
    struct Tick: Sendable, Equatable {
        var cue: Timeline.Cue?
        /// Play a countdown tap (each of the last 5 seconds before the next segment).
        var countdownTick = false
        var segmentChanged = false
        var finished = false
    }

    let timeline: Timeline
    /// Active seconds before `resumedAt`.
    private(set) var accumulated: Double = 0
    /// When the current running stretch began; nil while paused or not started.
    private(set) var resumedAt: Date?
    /// Where each segment reached began.
    private(set) var marks: [Mark] = []
    /// Recent pace in seconds per metre (last ~30 s); nil until there's enough distance.
    private(set) var pace: Double?

    private var lastCueCheck = -1.0
    private var lastCountdown = 0
    private var paceSamples: [(t: Double, d: Double)] = []

    init(plan: PlanDay) { timeline = Timeline(plan: plan) }

    /// What it takes to carry on after the app is relaunched mid-run (see RunRecovery).
    struct Saved: Codable, Sendable, Equatable {
        var dayID: String
        var accumulated: Double
        var resumedAt: Date?
        var marks: [Mark]
        var lastCueCheck: Double
    }

    var saved: Saved {
        Saved(dayID: plan.id, accumulated: accumulated, resumedAt: resumedAt, marks: marks,
              lastCueCheck: lastCueCheck)
    }

    init?(_ saved: Saved) {
        guard let plan = C25KPlan.day(id: saved.dayID) else { return nil }
        self.init(plan: plan)
        accumulated = saved.accumulated
        resumedAt = saved.resumedAt
        marks = saved.marks
        lastCueCheck = saved.lastCueCheck
    }

    /// Call once after restoring a clock that was still running. Time kept passing while
    /// the app was gone, so this notes the segments that began meanwhile and returns the
    /// current one's opening cue if it was missed. Other missed cues ("Ten seconds") are
    /// stale by now and are dropped.
    mutating func catchUp(at date: Date, distance: Double) -> Timeline.Cue? {
        let e = elapsed(at: date)
        let index = timeline.position(at: e).index
        let missed = (marks.last?.index ?? -1) + 1
        if missed <= index {
            for i in missed...index {
                marks.append(Mark(index: i, elapsed: Double(timeline.starts[i]), distance: distance))
            }
        }
        let start = timeline.starts[index]
        let cue = Double(start) > lastCueCheck ? timeline.cues.first { $0.at == start } : nil
        lastCueCheck = max(lastCueCheck, e)
        return cue
    }

    var plan: PlanDay { timeline.plan }
    var isRunning: Bool { resumedAt != nil }

    func elapsed(at date: Date = .now) -> Double {
        accumulated + (resumedAt.map { date.timeIntervalSince($0) } ?? 0)
    }

    mutating func start(at date: Date) {
        accumulated = 0
        resumedAt = date
        marks = [Mark(index: 0, elapsed: 0, distance: 0)]
        lastCueCheck = -1
        lastCountdown = 0
        paceSamples = []
        pace = nil
    }

    mutating func pause(at date: Date) {
        guard isRunning else { return }
        accumulated = elapsed(at: date)
        resumedAt = nil
    }

    mutating func resume(at date: Date) {
        guard !isRunning else { return }
        resumedAt = date
    }

    /// Jump to `target` seconds of active time; cues before it are skipped.
    mutating func jump(to target: Double, at date: Date) {
        accumulated += target - elapsed(at: date)
        lastCueCheck = target - 0.01
    }

    /// Jump to the start of the next segment (its start cue fires on the next tick).
    mutating func skip(at date: Date) {
        jump(to: Double(timeline.nextSegmentStart(after: elapsed(at: date))), at: date)
    }

    /// Freezes the clock and returns the active seconds, capped at the plan's length.
    mutating func stop(at date: Date) -> Int {
        let active = Int(min(elapsed(at: date), Double(timeline.total)))
        accumulated = Double(active)
        resumedAt = nil
        return active
    }

    mutating func tick(at date: Date, distance: Double, voice: VoiceCues = .on, motivation: Bool) -> Tick {
        var out = Tick()
        guard isRunning else { return out }
        let e = elapsed(at: date)
        let due = timeline.cues(after: lastCueCheck, through: e)
            .filter { $0.spoken(voice, motivation: motivation) != nil || $0.haptic != .none }
        lastCueCheck = e
        let pos = timeline.position(at: e)
        // If several are due at once (after a skip, or the app was held up), only the latest
        // is relevant, except that being told to run or walk comes first while there's
        // still more than half of it to go.
        let opening = pos.progress < 0.5 ? due.last { $0.at == timeline.starts[pos.index] } : nil
        out.cue = opening ?? due.last

        if marks.last?.index != pos.index {
            marks.append(Mark(index: pos.index, elapsed: e, distance: distance))
            out.segmentChanged = true
        }
        let left = Int(pos.segmentRemaining.rounded(.up))
        if pos.index + 1 < timeline.plan.segments.count, (1...5).contains(left), left != lastCountdown {
            out.countdownTick = true
        }
        lastCountdown = left
        out.finished = timeline.isFinished(at: e)
        return out
    }

    /// Feed the running distance total (metres) to keep `pace` current.
    mutating func record(distance: Double, at date: Date) {
        let now = elapsed(at: date)
        paceSamples.append((now, distance))
        paceSamples.removeAll { now - $0.t > 30 }
        guard let first = paceSamples.first, now - first.t >= 10, distance - first.d >= 10 else {
            if now - (paceSamples.first?.t ?? now) >= 20 { pace = nil }   // standing still
            return
        }
        pace = (now - first.t) / (distance - first.d)
    }

    /// Time and distance of each segment reached, for the summary.
    func intervals(activeSeconds: Int, distance: Double) -> [IntervalSplit] {
        marks.enumerated().map { i, m in
            let next = i + 1 < marks.count ? marks[i + 1] : Mark(index: m.index, elapsed: Double(activeSeconds), distance: distance)
            let meters = next.distance - m.distance
            return IntervalSplit(kind: timeline.plan.segments[m.index].kind,
                                 seconds: Int((next.elapsed - m.elapsed).rounded()),
                                 meters: meters > 0 ? meters : nil)
        }
    }
}
