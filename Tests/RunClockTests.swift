import XCTest
@testable import C25K

final class RunClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    private var w1d1: PlanDay { C25KPlan.day(id: "w1d1")! }

    func testPauseStopsTheClock() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        c.pause(at: at(100))
        XCTAssertEqual(c.elapsed(at: at(500)), 100)
        c.resume(at: at(500))
        XCTAssertEqual(c.elapsed(at: at(530)), 130)
    }

    func testOpeningCueAndEveryCueOnce() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        var spoken: [String] = []
        for s in stride(from: 0.0, through: 1800, by: 0.25) {
            if let cue = c.tick(at: at(s), distance: 0, motivation: true).cue { spoken.append(cue.text) }
        }
        XCTAssertTrue(spoken.first!.contains("week 1, day 1"))
        XCTAssertEqual(spoken.count, c.timeline.cues.count)
        XCTAssertEqual(spoken.last, "Workout complete. Nice job!")
    }

    func testMotivationOffDropsEncouragement() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        var spoken: [String] = []
        for s in stride(from: 0.0, through: 1800, by: 0.25) {
            if let cue = c.tick(at: at(s), distance: 0, motivation: false).cue,
               let text = cue.spoken(motivation: false) { spoken.append(text) }
        }
        XCTAssertFalse(spoken.contains(Motivation.recovery[0]))
        XCTAssertEqual(spoken.count, c.timeline.cues.filter { !$0.motivational || $0.plain != nil }.count)
    }

    func testFiveCountdownTapsBeforeEachChange() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        var taps = 0
        for s in stride(from: 0.0, through: 301, by: 0.25) {
            if c.tick(at: at(s), distance: 0, motivation: true).countdownTick { taps += 1 }
        }
        XCTAssertEqual(taps, 5)   // 5…1 before the first run at 300 s
    }

    func testSkipJumpsToNextSegmentAndSpeaksItsCue() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        _ = c.tick(at: at(10), distance: 0, motivation: true)
        c.skip(at: at(10))
        XCTAssertEqual(c.elapsed(at: at(10)), 300)
        let r = c.tick(at: at(10.25), distance: 0, motivation: true)
        XCTAssertTrue(r.cue!.text.hasPrefix("Start running"))
        XCTAssertTrue(r.segmentChanged)
    }

    func testHeldUpAppStillSaysToRun() {
        // Ticks stop just before each run and return well into it, with a later cue due too.
        for day in C25KPlan.days {
            let t = Timeline(plan: day)
            for i in day.segments.indices where day.segments[i].kind.isRun {
                var c = RunClock(plan: day)
                c.start(at: t0)
                let start = Double(t.starts[i])
                _ = c.tick(at: at(start - 1), distance: 0, motivation: true)
                let late = Double(day.segments[i].seconds) * 0.45
                XCTAssertEqual(c.tick(at: at(start + late), distance: 0, motivation: true).cue?.at, t.starts[i], day.id)
            }
        }
    }

    func testHeldUpNearTheEndOfARunSaysTheLatestCue() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        _ = c.tick(at: at(299), distance: 0, motivation: true)
        XCTAssertEqual(c.tick(at: at(352), distance: 0, motivation: true).cue?.text, "Ten seconds.")
    }

    func testFinishAndIntervals() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        var finished = false
        var d = 0.0
        for s in stride(from: 0.0, through: 1800, by: 1) {
            d = s * 2   // 2 m/s
            finished = c.tick(at: at(s), distance: d, motivation: true).finished
        }
        XCTAssertTrue(finished)
        let active = c.stop(at: at(1805))
        XCTAssertEqual(active, 1800)
        let splits = c.intervals(activeSeconds: active, distance: d)
        XCTAssertEqual(splits.count, w1d1.segments.count)
        XCTAssertEqual(splits[1].kind, .run)
        XCTAssertEqual(splits[1].seconds, 60)
        XCTAssertEqual(splits[1].meters!, 120, accuracy: 3)
    }

    func testPace() {
        var c = RunClock(plan: w1d1)
        c.start(at: t0)
        for s in stride(from: 0.0, through: 30, by: 5) { c.record(distance: s * 3, at: at(s)) }
        XCTAssertEqual(c.pace!, 1.0 / 3, accuracy: 0.01)
    }

    func testOldRecordsAndUnknownSourceDecode() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","dayID":"w1d1","date":0,"activeSeconds":1800,"completed":true,"source":"treadmill"}"#
        let r = try JSONDecoder().decode(RunRecord.self, from: Data(json.utf8))
        XCTAssertEqual(r.source, .watch)
        XCTAssertNil(r.intervals)
    }
}
