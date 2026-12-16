import ActivityKit
import Foundation

/// Starts, updates and ends the run's Live Activity. Updates only when the segment or
/// pause state changes; the countdown itself ticks on its own (Text(timerInterval:)).
@MainActor
final class RunActivityController {
    private var activity: Activity<RunActivityAttributes>?
    private var lastKey: String?

    func update(plan: PlanDay, elapsed: Double, paused: Bool, now: Date = .now) {
        let timeline = Timeline(plan: plan)
        let pos = timeline.position(at: elapsed)
        let key = "\(plan.id)-\(pos.index)-\(paused)"
        guard key != lastKey else { return }
        lastKey = key

        let kind = pos.segment.kind
        let title: String
        if let n = timeline.runNumber(at: pos.index), n.of > 1 {
            title = "RUN \(n.number)/\(n.of)"
        } else {
            switch kind {
            case .run: title = "RUN"
            case .walk: title = "WALK"
            case .warmup: title = "WARM-UP"
            case .cooldown: title = "COOL-DOWN"
            }
        }
        let next = pos.index + 1 < plan.segments.count ? plan.segments[pos.index + 1] : nil
        let start = now.addingTimeInterval(-pos.segmentElapsed)
        let state = RunActivityAttributes.ContentState(
            kind: kind.rawValue, title: title,
            segmentStart: start, segmentEnd: start.addingTimeInterval(Double(pos.segment.seconds)),
            paused: paused, remaining: Int(pos.segmentRemaining.rounded(.up)),
            next: next.map { "Next: \($0.kind == .run ? "Run" : "Walk") \(Format.clock($0.seconds))" },
            workoutEnd: now.addingTimeInterval(pos.totalRemaining))
        let content = ActivityContent(state: state, staleDate: nil)

        // After a relaunch mid-run the old Live Activity is still up; keep using it.
        if activity == nil { activity = Activity<RunActivityAttributes>.activities.first }
        if let activity {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: RunActivityAttributes(dayTitle: plan.title),
                                             content: content, pushType: nil)
        }
    }

    func end() {
        lastKey = nil
        guard let a = activity else { return }
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Takes down Live Activities left by a run the app didn't get to end.
    func endLeftovers() {
        for a in Activity<RunActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
