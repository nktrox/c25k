import XCTest
@testable import C25K

final class CueClipTests: XCTestCase {
    /// Every phrase the app speaks has a recording. If this fails after changing cue
    /// wording, run scripts/make-cues.sh.
    func testEveryCueHasAClip() {
        let cues = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Cues")
        var phrases = Set(CueClips.extras + [CueClips.sample])
        for day in C25KPlan.days { for cue in Timeline(plan: day).cues { phrases.insert(cue.text) } }
        let missing = phrases.filter {
            !FileManager.default.fileExists(atPath: cues.appendingPathComponent(CueClips.key($0) + ".m4a").path)
        }
        XCTAssertEqual(missing.sorted(), [])
    }

    func testClipsAreBundled() {
        XCTAssertNotNil(CueClips.url(for: CueClips.sample))
    }

    func testKey() {
        XCTAssertEqual(CueClips.key("Start running for 3 minutes. Run 1 of 2."), "start-running-for-3-minutes-run-1-of-2")
        XCTAssertEqual(CueClips.key("Great work, that's the last run."), "great-work-that-s-the-last-run")
    }

    func testWarmupWording() {
        let first = Timeline(plan: C25KPlan.days[0]).cues[0].text
        XCTAssertTrue(first.contains("brisk 5-minute walk"), first)
    }
}
