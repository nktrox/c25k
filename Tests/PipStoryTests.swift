import XCTest
@testable import C25K

final class PipStoryTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func run(_ id: String, daysAgo: Int, completed: Bool = true,
                     source: RunRecord.Source = .watch) -> RunRecord {
        RunRecord(dayID: id, date: now.addingTimeInterval(Double(-daysAgo) * 86_400),
                  activeSeconds: 1800, completed: completed, source: source)
    }
    private func day(_ id: String) -> PlanDay { C25KPlan.day(id: id)! }

    func testFirstLaunchIntroducesPip() {
        let line = PipStory.greeting(next: day("w1d1"), records: [], now: now, calendar: cal)
        XCTAssertEqual(line.title, "Hi, I'm Pip!")
    }

    func testRanTodaySaysRest() {
        let line = PipStory.greeting(next: day("w1d2"), records: [run("w1d1", daysAgo: 0)], now: now, calendar: cal)
        XCTAssertEqual(line.title, "Nice run today!")
    }

    func testMarkedDoneTodayIsNotARun() {
        let records = [run("w2d1", daysAgo: 0, source: .manual), run("w2d2", daysAgo: 0, source: .manual),
                       run("w2d3", daysAgo: 0, completed: false)]
        let line = PipStory.greeting(next: day("w2d3"), records: records, now: now, calendar: cal)
        XCTAssertNotEqual(line.title, "Nice run today!")
        XCTAssertNotEqual(line.title, "Hi, I'm Pip!")
    }

    func testMarkingDaysDoneDoesNotHideALongGap() {
        let records = [run("w2d1", daysAgo: 10), run("w2d2", daysAgo: 0, source: .manual)]
        XCTAssertEqual(PipStory.greeting(next: day("w2d3"), records: records, now: now, calendar: cal).title, "Welcome back!")
    }

    func testLongGapWelcomesBack() {
        let line = PipStory.greeting(next: day("w2d1"), records: [run("w1d3", daysAgo: 10)], now: now, calendar: cal)
        XCTAssertEqual(line.mood, .encouraging)
        XCTAssertTrue(line.message.contains("10 days"), line.message)
    }

    func testNewWeekAndBigDays() {
        XCTAssertEqual(PipStory.greeting(next: day("w4d1"), records: [run("w3d3", daysAgo: 2)], now: now, calendar: cal).title, "Week 4")
        XCTAssertEqual(PipStory.greeting(next: day("w5d3"), records: [run("w5d2", daysAgo: 2)], now: now, calendar: cal).title, "The big one")
        XCTAssertEqual(PipStory.greeting(next: nil, records: [run("w9d3", daysAgo: 2)], now: now, calendar: cal).mood, .cheering)
    }

    func testEverydayGreetingNamesTheDay() {
        let line = PipStory.greeting(next: day("w2d2"), records: [run("w2d1", daysAgo: 2)], now: now, calendar: cal)
        XCTAssertFalse(line.title.contains("{day}"), line.title)
    }

    func testReactions() {
        XCTAssertEqual(PipStory.reaction(to: run("w3d3", daysAgo: 0)).title, "Week 3 done!")
        XCTAssertEqual(PipStory.reaction(to: run("w3d2", daysAgo: 0, completed: false)).mood, .encouraging)
        XCTAssertEqual(PipStory.reaction(to: run("w9d3", daysAgo: 0)).title, "You did it!")
    }

    func testMilestoneOnlyTheFirstTime() {
        let first = run("w5d3", daysAgo: 0)
        XCTAssertEqual(PipStory.milestone(for: first, records: [first])?.title, "20 minutes!")
        let earlier = run("w5d3", daysAgo: 5)
        XCTAssertNil(PipStory.milestone(for: first, records: [earlier, first]))
        XCTAssertNil(PipStory.milestone(for: run("w5d2", daysAgo: 0), records: []))
        XCTAssertNil(PipStory.milestone(for: run("w1d1", daysAgo: 0, completed: false), records: []))
    }
}
