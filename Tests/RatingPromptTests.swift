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

    func testNotAtOtherTimes() {
        for records in [[], [run("w1d2", hoursAgo: 1)], [run("w1d3", hoursAgo: 72)],
                        [run("w1d3", hoursAgo: 1, completed: false)],
                        [run("w1d3", hoursAgo: 1, source: .manual)],
                        [run("w1d3", hoursAgo: 20), run("w2d1", hoursAgo: 1, completed: false)]] {
            XCTAssertFalse(RatingPrompt.shouldAsk(records: records, lastAsked: nil, now: now))
        }
    }

    func testLeavesTimeBetweenAsks() {
        let records = [run("w2d3", hoursAgo: 1)]
        XCTAssertFalse(RatingPrompt.shouldAsk(records: records, lastAsked: now.addingTimeInterval(-7 * 86_400), now: now))
        XCTAssertTrue(RatingPrompt.shouldAsk(records: records, lastAsked: now.addingTimeInterval(-61 * 86_400), now: now))
    }

    func testCoffeeLinkOnlyOnTheUSStore() {
        XCTAssertTrue(CoffeeLink.isAllowed(storefront: "USA"))
        XCTAssertFalse(CoffeeLink.isAllowed(storefront: "GBR"))
        XCTAssertFalse(CoffeeLink.isAllowed(storefront: nil))
    }
}
