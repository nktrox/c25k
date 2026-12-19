import XCTest
@testable import C25K

final class NextDayTests: XCTestCase {
    private func next(_ done: Set<String>) -> String? {
        C25KPlan.next { done.contains($0.id) }?.id
    }

    func testStartsAtTheBeginning() {
        XCTAssertEqual(next([]), "w1d1")
    }

    func testFollowsOnInOrder() {
        XCTAssertEqual(next(["w1d1", "w1d2"]), "w1d3")
        XCTAssertEqual(next(["w1d1", "w1d2", "w1d3"]), "w2d1")
    }

    func testJumpsPastTheFurthestDayDone() {
        XCTAssertEqual(next(["w1d1", "w2d1"]), "w2d2")
        XCTAssertEqual(next(["w3d2"]), "w3d3")
    }

    func testFillingInASkippedDayDoesNotMoveNextBack() {
        XCTAssertEqual(next(["w1d1", "w2d1", "w1d2"]), "w2d2")
    }

    func testUndoingTheFurthestDayFallsBackToTheOneBefore() {
        XCTAssertEqual(next(["w1d1", "w1d2"]), "w1d3")   // w2d1 marked not done again
    }

    func testFinishedOnceTheLastDayIsDoneEvenWithGaps() {
        XCTAssertNil(next(["w9d3"]))
        XCTAssertNil(next(Set(C25KPlan.days.map(\.id))))
        XCTAssertEqual(next(["w9d2"]), "w9d3")
    }

    func testCurrentWeek() {
        XCTAssertEqual(C25KPlan.currentWeek(next: C25KPlan.day(id: "w3d3")), 3)
        XCTAssertEqual(C25KPlan.currentWeek(next: nil), 9)
    }
}
