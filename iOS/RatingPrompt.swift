import StoreKit
import SwiftUI

/// Asks for an App Store rating with Apple's own prompt, once a week of the plan is done.
/// Runs done on the watch reach the iPhone whenever its app next opens, which may be days
/// later, so the ask waits for a week finished since the last one rather than for a fresh
/// run. iOS has the last word: it shows the prompt at most three times a year, and not at
/// all if the user has turned these off.
enum RatingPrompt {
    static let minDaysBetween = 60.0
    /// A finished week older than this is too old to celebrate: someone back from a break
    /// isn't greeted with a rating request.
    static let maxWeekAgeDays = 14.0

    /// True when a week was finished in the last two weeks, the latest run wasn't ended
    /// early, and we haven't asked lately. Days marked done by hand don't count.
    static func shouldAsk(records: [RunRecord], lastAsked: Date?, now: Date = .now) -> Bool {
        let runs = records.filter { $0.source != .manual }
        guard let latest = runs.max(by: { $0.date < $1.date }), latest.completed else { return false }
        if let lastAsked, now.timeIntervalSince(lastAsked) < minDaysBetween * 86_400 { return false }
        // With 60 days between asks and 14 days to celebrate, any week that qualifies was
        // finished after the last ask.
        return runs.contains { run in
            run.completed && run.planDay?.day == 3
                && (0..<(maxWeekAgeDays * 86_400)).contains(now.timeIntervalSince(run.date))
        }
    }

    /// How long the app must sit quiet before asking: briefly after a run's summary is
    /// closed, longer otherwise, so someone who opened the app to start a run has tapped
    /// Start before the prompt can appear.
    static func wait(afterRun: Bool) -> Duration { afterRun ? .seconds(2) : .seconds(10) }
}

/// Waits for a quiet moment: app open, no run or summary on screen, and either a run just
/// ended or the app has sat open for a while.
struct AsksForRating: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @Environment(ProgressStore.self) private var store
    @Environment(PhoneWorkout.self) private var workout
    @AppStorage("ratingAskedAt") private var askedAt = 0.0
    /// A run's summary was closed since the app last came to the front.
    @State private var runJustEnded = false

    private struct Moment: Equatable { let quiet: Bool; let latest: UUID? }

    func body(content: Content) -> some View {
        let quiet = scenePhase == .active && !workout.isPresenting
        content
            .onChange(of: workout.isPresenting) { was, now in
                if was && !now { runJustEnded = true }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { runJustEnded = false }
            }
            .task(id: Moment(quiet: quiet, latest: store.records.first?.id)) {
                let lastAsked = askedAt > 0 ? Date(timeIntervalSinceReferenceDate: askedAt) : nil
                guard quiet, RatingPrompt.shouldAsk(records: store.records, lastAsked: lastAsked) else { return }
                // Wait out the short delay first, so runJustEnded has caught up with a
                // summary that was closed just now.
                let short = RatingPrompt.wait(afterRun: true)
                try? await Task.sleep(for: short)
                if !runJustEnded { try? await Task.sleep(for: RatingPrompt.wait(afterRun: false) - short) }
                guard !Task.isCancelled else { return }
                runJustEnded = false
                askedAt = Date.now.timeIntervalSinceReferenceDate
                requestReview()
            }
    }
}
