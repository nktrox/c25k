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
        XCTAssertEqual(C25KPlan.day(id: "w2d2")?.summary, "6 × (Run 1:30 · Walk 2:00)")
        XCTAssertEqual(C25KPlan.day(id: "w3d1")?.summary, "Runs of 1½, 3, 1½ and 3 min")
        XCTAssertEqual(C25KPlan.day(id: "w4d1")?.summary, "Runs of 3, 5, 3 and 5 min")
        XCTAssertEqual(C25KPlan.day(id: "w5d2")?.summary, "Runs of 8 and 8 min")
        XCTAssertEqual(C25KPlan.day(id: "w5d3")?.summary, "Run 20:00")
        XCTAssertEqual(C25KPlan.day(id: "w9d3")?.summary, "Run 30:00")
        let lengths = ["w1d1": "8 runs of 1 min", "w2d2": "6 runs of 1½ min", "w3d1": "Runs of 1½, 3, 1½ and 3 min",
                       "w4d1": "Runs of 3, 5, 3 and 5 min", "w5d2": "2 runs of 8 min", "w5d3": "1 run of 20 min"]
        for (id, text) in lengths { XCTAssertEqual(C25KPlan.day(id: id)?.runLengths, text) }
        // Every day's line is short enough for one line on a phone.
        for day in C25KPlan.days {
            XCTAssertLessThanOrEqual(day.summary.count, 32, day.id)
            XCTAssertLessThanOrEqual(day.runLengths.count, 32, day.id)
        }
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

final class MotivationTests: XCTestCase {
    /// Cues never land on the same second, and leave time for the previous phrase.
    func testCuesAreSpacedOut() {
        for day in C25KPlan.days {
            let at = Timeline(plan: day).cues.map(\.at)
            for (a, b) in zip(at, at.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b - a, 10, "\(day.id): cues at \(a) and \(b)")
            }
        }
    }

    func testMotivationOffKeepsInstructions() {
        let t = Timeline(plan: C25KPlan.day(id: "w9d3")!)
        let spoken = t.cues.compactMap { $0.spoken(motivation: false) }
        XCTAssertTrue(spoken.contains("One minute left."))
        XCTAssertEqual(spoken.last, "Workout complete. Nice job!")
        XCTAssertFalse(spoken.contains { $0.contains("minutes done") })
        XCTAssertEqual(t.cues.last?.text, Motivation.finish(t.plan))
    }

    func testEncouragementPlacement() {
        let t = Timeline(plan: C25KPlan.day(id: "w1d1")!)
        XCTAssertEqual(t.cues(after: 19, through: 20).first?.motivational, true)
        // 15 s into the first recovery walk (run ends at 360).
        XCTAssertEqual(t.cues(after: 374, through: 375).first?.text, Motivation.recovery[0])
        XCTAssertEqual(t.runNumber(at: 1)?.number, 1)
        XCTAssertEqual(t.runNumber(at: 3)?.number, 2)
        XCTAssertEqual(t.runNumber(at: 3)?.of, 8)
        XCTAssertNil(t.runNumber(at: 0))
    }

    func testPaceFormat() {
        XCTAssertEqual(Format.pace(0.36, metric: true), "6'00\"")
        XCTAssertEqual(Format.pace(nil, metric: true), "--")
    }
}
