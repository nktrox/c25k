import XCTest
@testable import C25K

final class VoiceCuesTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// Everything a whole run says with the given level, as RunClock delivers it.
    private func spoken(_ id: String, _ voice: VoiceCues, motivation: Bool = true) -> [String] {
        var c = RunClock(plan: C25KPlan.day(id: id)!)
        c.start(at: t0)
        var out: [String] = []
        for s in stride(from: 0.0, through: Double(c.timeline.total) + 1, by: 0.25) {
            if let cue = c.tick(at: t0.addingTimeInterval(s), distance: 0, voice: voice, motivation: motivation).cue,
               let text = cue.spoken(voice, motivation: motivation) { out.append(text) }
        }
        return out
    }

    func testReducedSaysOnlyWhenToChangeAndWhenDone() {
        XCTAssertEqual(spoken("w1d1", .reduced), [
            "Starting week 1, day 1. Warm up with a brisk 5-minute walk.",
            "Start running for 1 minute. Run 1 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 2 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 3 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 4 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 5 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 6 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Run 7 of 8.", "Walk for 1 and a half minutes.",
            "Start running for 1 minute. Last run!", "Walk for 1 and a half minutes.",
            "Great work, that's the last run. Cool down with a 5-minute walk.",
            "Workout complete. Nice job!",
        ])
    }

    func testReducedDropsTheExtrasOnEveryDay() {
        let extras = ["Ten seconds.", "One minute left.", "Halfway through this run.", "Get ready to run."]
        for day in C25KPlan.days {
            let reduced = spoken(day.id, .reduced)
            let basic = day.segments.count + 1   // one per segment, and "complete"
            XCTAssertEqual(reduced.count, basic, day.id)
            XCTAssertTrue(Set(reduced).isDisjoint(with: extras), day.id)
            let motivational = Set(Timeline(plan: day).cues.filter(\.motivational).map(\.text))
            XCTAssertTrue(Set(reduced).isDisjoint(with: motivational), day.id)
        }
    }

    func testReducedEndsPlainlyEvenOnMilestoneDays() {
        XCTAssertEqual(spoken("w9d3", .reduced).last, "Workout complete. Nice job!")
        XCTAssertNotEqual(spoken("w9d3", .on).last, "Workout complete. Nice job!")
    }

    func testReducedIgnoresTheMotivationSwitch() {
        XCTAssertEqual(spoken("w3d1", .reduced, motivation: true), spoken("w3d1", .reduced, motivation: false))
    }

    func testOnIsUnchangedAndOffIsSilent() {
        let t = Timeline(plan: C25KPlan.day(id: "w5d2")!)
        XCTAssertEqual(t.cues.map { $0.spoken(.on, motivation: true) }, t.cues.map { $0.spoken(motivation: true) })
        XCTAssertGreaterThan(spoken("w5d2", .on).count, spoken("w5d2", .reduced).count)
        XCTAssertTrue(spoken("w5d2", .off).isEmpty)
    }

    func testHapticsStillComeForDroppedCues() {
        var c = RunClock(plan: C25KPlan.day(id: "w1d1")!)
        c.start(at: t0)
        var haptics = 0
        for s in stride(from: 0.0, through: 1801, by: 0.25) {
            if let cue = c.tick(at: t0.addingTimeInterval(s), distance: 0, voice: .off, motivation: true).cue,
               cue.haptic != .none { haptics += 1 }
        }
        XCTAssertEqual(haptics, Timeline(plan: C25KPlan.day(id: "w1d1")!).cues.filter { $0.haptic != .none }.count)
    }

    func testEveryReducedPhraseHasARecording() {
        for day in C25KPlan.days {
            for text in spoken(day.id, .reduced) {
                XCTAssertNotNil(CueClips.url(for: text), "\(day.id): \(text)")
            }
        }
    }

    // MARK: Settings

    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    func testSettingsFromOlderVersionsKeepTheirChoice() throws {
        XCTAssertEqual(try decode(#"{"voiceCues":false}"#).voiceCueLevel, .off)
        XCTAssertEqual(try decode(#"{"voiceCues":true}"#).voiceCueLevel, .on)
        XCTAssertEqual(try decode("{}").voiceCueLevel, .on)
    }

    func testRoundTripsAndStillWritesOnOffForOlderVersions() throws {
        var s = Settings()
        s.voiceCueLevel = .reduced
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: data).voiceCueLevel, .reduced)
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(raw["voiceCues"] as? Bool, true, "1.1 should hear cues, not silence")
        s.voiceCueLevel = .off
        let off = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        XCTAssertEqual(off["voiceCues"] as? Bool, false)
    }

    func testAnUnknownLevelFromANewerVersionFallsBack() throws {
        XCTAssertEqual(try decode(#"{"voiceCues":true,"voiceCueLevel":"whisper"}"#).voiceCueLevel, .on)
        XCTAssertEqual(try decode(#"{"voiceCues":false,"voiceCueLevel":"whisper"}"#).voiceCueLevel, .off)
    }

    /// Version 1.1's Settings, reduced to the key that changed: it must still read 1.2's.
    private struct OldSettings: Decodable { var voiceCues: Bool }

    func testVersion11CanStillReadTheSyncedState() throws {
        var state = SyncState()
        state.settings.voiceCueLevel = .reduced
        let data = try JSONEncoder().encode(state)
        struct OldState: Decodable { var settings: OldSettings }
        XCTAssertTrue(try JSONDecoder().decode(OldState.self, from: data).settings.voiceCues)
    }
}
