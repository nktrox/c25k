import XCTest
@testable import C25K

final class WatchStartTests: XCTestCase {
    func testARunThatBeganIsNeverCalledAFailure() {
        for openFailed in [false, true] {
            for elapsed in stride(from: 0.0, through: 120, by: 1) {
                let o = WatchStart.outcome(elapsed: elapsed, openFailed: openFailed, sinceBegan: elapsed / 2)
                XCTAssertTrue(o == .wait || o == .startedNotConnected, "\(o)")
            }
        }
        XCTAssertEqual(WatchStart.outcome(elapsed: 20, openFailed: false, sinceBegan: 7), .startedNotConnected)
    }

    func testWaitsLongEnoughForASlowWatch() {
        // Opening the app, waiting for the day, 3-2-1 and connecting can pass 15 seconds.
        XCTAssertEqual(WatchStart.outcome(elapsed: 25, openFailed: false, sinceBegan: nil), .wait)
        XCTAssertEqual(WatchStart.outcome(elapsed: 30, openFailed: false, sinceBegan: nil), .noAnswer)
    }

    func testAFailedOpenIsNotFinalStraightAway() {
        XCTAssertEqual(WatchStart.outcome(elapsed: 1, openFailed: true, sinceBegan: nil), .wait)
        XCTAssertEqual(WatchStart.outcome(elapsed: 12, openFailed: true, sinceBegan: nil), .notOpened)
    }

    func testRetriesSlowDownToOnceAMinute() {
        XCTAssertEqual((1...7).map { WatchStart.retryDelay(failures: $0) }, [2, 4, 8, 16, 32, 60, 60])
    }
}
