import XCTest
@testable import C25K

final class RatingPromptTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 10_000_000)

    private func run(_ day: String, hoursAgo: Double, completed: Bool = true, source: RunRecord.Source = .watch) -> RunRecord {
        RunRecord(dayID: day, date: now.addingTimeInterval(-hoursAgo * 3600), activeSeconds: 1800,
                  completed: completed, source: source)
    }

    func testAsksAfterAFinishedWeek() {
        XCTAssertTrue(RatingPrompt.shouldAsk(records: [run("w1d2", hoursAgo: 50), run("w1d3", hoursAgo: 1)], lastAsked: nil, now: now))
    }

    /// Watch runs reach the iPhone when its app next opens, which may be days later.
    func testAsksWhenThePhoneOpensDaysLater() {
        XCTAssertTrue(RatingPrompt.shouldAsk(records: [run("w1d3", hoursAgo: 72)], lastAsked: nil, now: now))
        XCTAssertTrue(RatingPrompt.shouldAsk(records: [run("w1d3", hoursAgo: 13 * 24)], lastAsked: nil, now: now))
    }

    func testAsksAfterTheNextWeekHasStarted() {
        let records = [run("w1d3", hoursAgo: 50), run("w2d1", hoursAgo: 2)]
        XCTAssertTrue(RatingPrompt.shouldAsk(records: records, lastAsked: nil, now: now))
    }

    func testNotAtOtherTimes() {
        for records in [[], [run("w1d2", hoursAgo: 1)],
                        [run("w1d3", hoursAgo: 15 * 24)],                       // too long ago
                        [run("w1d3", hoursAgo: 1, completed: false)],
                        [run("w1d3", hoursAgo: 1, source: .manual)],
                        [run("w1d3", hoursAgo: 20), run("w2d1", hoursAgo: 1, completed: false)],   // just ended early
                        [run("w1d3", hoursAgo: -1)]] {                         // dated in the future
            XCTAssertFalse(RatingPrompt.shouldAsk(records: records, lastAsked: nil, now: now))
        }
    }

    func testAsksAgainAfterAnEarlyEndOnceARunIsFinished() {
        let records = [run("w1d3", hoursAgo: 50), run("w2d1", hoursAgo: 26, completed: false), run("w2d1", hoursAgo: 1)]
        XCTAssertTrue(RatingPrompt.shouldAsk(records: records, lastAsked: nil, now: now))
    }

    func testLeavesTimeBetweenAsks() {
        let records = [run("w2d3", hoursAgo: 1)]
        XCTAssertFalse(RatingPrompt.shouldAsk(records: records, lastAsked: now.addingTimeInterval(-7 * 86_400), now: now))
        XCTAssertTrue(RatingPrompt.shouldAsk(records: records, lastAsked: now.addingTimeInterval(-61 * 86_400), now: now))
    }

    /// A week finished before the last ask doesn't bring another, even once 60 days pass.
    func testNotForAWeekFinishedBeforeTheLastAsk() {
        let records = [run("w3d3", hoursAgo: 65 * 24), run("w4d1", hoursAgo: 1)]
        XCTAssertFalse(RatingPrompt.shouldAsk(records: records, lastAsked: now.addingTimeInterval(-61 * 86_400), now: now))
    }

    func testWaitsLongerUnlessARunJustEnded() {
        XCTAssertLessThan(RatingPrompt.wait(afterRun: true), RatingPrompt.wait(afterRun: false))
    }

    func testCoffeeLinkOnlyOnTheUSStore() {
        XCTAssertTrue(CoffeeLink.isAllowed(storefront: "USA"))
        XCTAssertFalse(CoffeeLink.isAllowed(storefront: "GBR"))
        XCTAssertFalse(CoffeeLink.isAllowed(storefront: nil))
    }
}
