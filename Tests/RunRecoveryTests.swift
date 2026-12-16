import XCTest
@testable import C25K

final class RunRecoveryTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    /// w1d1 (5 min warm-up, then 1:00 run / 1:30 walk) ticked up to `seconds`, then saved.
    private func run(to seconds: Double, distance: Double = 500, paused: Bool = false, recoveries: Int = 0) -> SavedRun {
        var c = RunClock(plan: C25KPlan.day(id: "w1d1")!)
        c.start(at: t0)
        for s in stride(from: 0.0, through: seconds, by: 0.25) {
            _ = c.tick(at: at(s), distance: distance * s / max(seconds, 1), motivation: true)
        }
        if paused { c.pause(at: at(seconds)) }
        return SavedRun(clock: c.saved, startDate: t0, savedAt: at(seconds), distance: distance, recoveries: recoveries)
    }

    func testSurvivesEncoding() throws {
        let r = run(to: 320)
        let back = try JSONDecoder().decode(SavedRun.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        XCTAssertEqual(RunClock(back.clock)?.elapsed(at: at(330)), 330)
    }

    func testResumesAfterAShortGapOnly() {
        let r = run(to: 320)
        XCTAssertTrue(RunRecovery.shouldResume(r, now: at(330)))
        XCTAssertFalse(RunRecovery.shouldResume(r, now: at(320 + 601)))
        XCTAssertFalse(RunRecovery.shouldResume(r, now: at(200)), "clock moved back")
    }

    func testDoesNotResumePastTheEndOrForever() {
        let total = Double(C25KPlan.day(id: "w1d1")!.totalSeconds)
        XCTAssertFalse(RunRecovery.shouldResume(run(to: total - 60), now: at(total + 30)))
        XCTAssertFalse(RunRecovery.shouldResume(run(to: 320, recoveries: 3), now: at(325)))
    }

    func testPausedRunStaysPaused() {
        let r = run(to: 320, paused: true)
        XCTAssertTrue(RunRecovery.shouldResume(r, now: at(500)))
        let c = RunClock(r.clock)!
        XCTAssertFalse(c.isRunning)
        XCTAssertEqual(c.elapsed(at: at(500)), 320)
    }

    func testCatchUpWithinASegmentSaysNothing() {
        var c = RunClock(run(to: 320).clock)!
        XCTAssertNil(c.catchUp(at: at(340), distance: 500))
        XCTAssertNil(c.tick(at: at(340.25), distance: 500, motivation: true).cue)
    }

    func testCatchUpSpeaksTheSegmentThatBeganMeanwhile() {
        var c = RunClock(run(to: 320).clock)!
        // Run 1 ended at 360, walk until 450, run 2 from 450.
        let cue = c.catchUp(at: at(455), distance: 500)
        XCTAssertEqual(cue?.text, "Start running for 1 minute. Run 2 of 8.")
        XCTAssertNil(c.tick(at: at(455.25), distance: 500, motivation: true).cue)
        XCTAssertEqual(c.marks.map(\.index), [0, 1, 2, 3])
        let splits = c.intervals(activeSeconds: 460, distance: 600)
        XCTAssertEqual(splits.map(\.seconds), [300, 60, 90, 10])
    }

    func testOldRunIsSavedAsItStood() {
        let r = RunRecovery.record(of: run(to: 320), source: .watch)!
        XCTAssertEqual(r.activeSeconds, 320)
        XCTAssertEqual(r.distanceMeters, 500)
        XCTAssertEqual(r.date, t0)
        XCTAssertFalse(r.completed)
        XCTAssertEqual(r.intervals?.map(\.seconds), [300, 20])
    }

    func testRunThatReachedTheEndCountsAsCompleted() {
        let total = Double(C25KPlan.day(id: "w1d1")!.totalSeconds)
        XCTAssertTrue(RunRecovery.record(of: run(to: total), source: .phone)!.completed)
    }
}
