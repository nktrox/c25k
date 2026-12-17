import StoreKit
import SwiftUI

/// Asks for an App Store rating with Apple's own prompt, just after a finished week.
/// iOS has the last word: it shows the prompt at most three times a year, and not at all
/// if the user has turned these off.
enum RatingPrompt {
    static let minDaysBetween = 60.0

    /// True when the latest run finished a week, recently, and we haven't asked lately.
    /// Days marked done by hand don't count.
    static func shouldAsk(records: [RunRecord], lastAsked: Date?, now: Date = .now) -> Bool {
        guard let latest = records.filter({ $0.source != .manual }).max(by: { $0.date < $1.date }),
              latest.completed, latest.planDay?.day == 3,
              (0..<(2 * 86_400)).contains(now.timeIntervalSince(latest.date)) else { return false }
        guard let lastAsked else { return true }
        return now.timeIntervalSince(lastAsked) >= minDaysBetween * 86_400
    }
}

/// Waits for a quiet moment: app open, no run or summary on screen.
struct AsksForRating: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @Environment(ProgressStore.self) private var store
    @Environment(PhoneWorkout.self) private var workout
    @AppStorage("ratingAskedAt") private var askedAt = 0.0

    private struct Moment: Equatable { let quiet: Bool; let latest: UUID? }

    func body(content: Content) -> some View {
        let quiet = scenePhase == .active && !workout.isPresenting
        content.task(id: Moment(quiet: quiet, latest: store.records.first?.id)) {
            let lastAsked = askedAt > 0 ? Date(timeIntervalSinceReferenceDate: askedAt) : nil
            guard quiet, RatingPrompt.shouldAsk(records: store.records, lastAsked: lastAsked) else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            askedAt = Date.now.timeIntervalSinceReferenceDate
            requestReview()
        }
    }
}
