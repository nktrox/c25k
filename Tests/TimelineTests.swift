import XCTest
@testable import C25K

final class TimelineTests: XCTestCase {
    func testPlanHas27DaysWithWarmupAndCooldown() {
        XCTAssertEqual(C25KPlan.days.count, 27)
        for d in C25KPlan.days {
            XCTAssertEqual(d.segments.first?.kind, .warmup)
            XCTAssertEqual(d.segments.last?.kind, .cooldown)
        }
    }

    func testKnownDurations() {
        XCTAssertEqual(C25KPlan.day(id: "w1d1")?.totalSeconds, 30 * 60)   // 5 + 20 + 5
        XCTAssertEqual(C25KPlan.day(id: "w5d3")?.runSeconds, 20 * 60)
        XCTAssertEqual(C25KPlan.day(id: "w9d3")?.runSeconds, 30 * 60)
        XCTAssertEqual(C25KPlan.day(id: "w1d1")?.summary, "8 × (Run 1:00 · Walk 1:30)")
        XCTAssertEqual(C25KPlan.day(id: "w5d2")?.summary, "Run 8:00 · Walk 5:00 · Run 8:00")
    }

    func testPosition() {
        let t = Timeline(plan: C25KPlan.day(id: "w1d1")!)
        XCTAssertEqual(t.position(at: 0).segment.kind, .warmup)
        let p = t.position(at: 330)          // 30 s into first run
        XCTAssertEqual(p.segment.kind, .run)
        XCTAssertEqual(p.segmentRemaining, 30)
        XCTAssertEqual(t.position(at: 360).segment.kind, .walk)
        XCTAssertEqual(t.position(at: 99_999).segment.kind, .cooldown)
        XCTAssertTrue(t.isFinished(at: 1800))
    }

    func testCuesFireOnceInOrder() {
        let t = Timeline(plan: C25KPlan.day(id: "w1d1")!)
        let opening = t.cues(after: -1, through: 0)
        XCTAssertEqual(opening.count, 1)
        XCTAssertTrue(opening[0].text.contains("week 1, day 1"))
        XCTAssertEqual(t.cues(after: 289, through: 290).first?.text, "Get ready to run.")
        XCTAssertTrue(t.cues(after: 299.9, through: 300).first!.text.hasPrefix("Start running for 1 minute"))
        XCTAssertEqual(t.cues(after: 1799, through: 1800).last?.haptic, .finish)
        // Every cue is reachable exactly once across a full sweep.
        var fired = 0, last = -1.0
        for s in stride(from: 0.0, through: 1800, by: 0.25) { fired += t.cues(after: last, through: s).count; last = s }
        XCTAssertEqual(fired, t.cues.count)
    }

    func testSkipTarget() {
        let t = Timeline(plan: C25KPlan.day(id: "w1d1")!)
        XCTAssertEqual(t.nextSegmentStart(after: 10), 300)
        XCTAssertEqual(t.nextSegmentStart(after: 1700), 1800)
    }
}
