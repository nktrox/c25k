import XCTest
@testable import C25K

/// Plays cues on made-up audio with made-up time, so trouble can be arranged exactly.
@MainActor
final class CueDeliveryTests: XCTestCase {
    private final class FakeAudio {
        var clock = 0.0
        var clipLength = 2.0
        /// Audio can't be used from the first of these times to the second.
        var blocked: [(Double, Double)] = []
        var playedAt: [Double] = []
        var finished: [String] = []
        var activations = 0
        var releases = 0
        private var text: String?
        private var startedAt = 0.0
        private(set) var completed = false

        func isBlocked(_ t: Double) -> Bool { blocked.contains { t >= $0.0 && t < $0.1 } }
        func play(_ t: String) -> Bool {
            completed = false
            text = nil
            guard !isBlocked(clock) else { return false }
            text = t; startedAt = clock; playedAt.append(clock)
            return true
        }
        func stop() { text = nil }
        func advance(_ s: Double) {
            let to = clock + s
            while clock < to - 0.001 {
                clock += 0.05
                guard let t = text else { continue }
                if isBlocked(clock) { text = nil } else if clock - startedAt >= clipLength {
                    text = nil; completed = true; finished.append(t)
                }
            }
        }
        var isPlaying: Bool { text != nil }
    }

    private struct Refused: Error {}

    private func make(_ a: FakeAudio, rerouted: @escaping () async -> Bool = { false }) -> CueDelivery {
        CueDelivery(output: .init(
            activate: { _ in a.activations += 1; if a.isBlocked(a.clock) { throw Refused() } },
            play: { a.play($0) }, isPlaying: { a.isPlaying }, completed: { a.completed }, stop: { a.stop() },
            rerouted: rerouted, release: { a.releases += 1 }),
            now: { Date(timeIntervalSinceReferenceDate: a.clock) },
            sleep: { a.advance($0); await Task.yield() })
    }

    private func finish(_ d: CueDelivery) async {
        for _ in 0..<5000 where d.isBusy { await Task.yield() }
        XCTAssertFalse(d.isBusy)
    }

    func testPlaysOnceWhenNothingIsWrong() async {
        let a = FakeAudio(), d = make(a)
        var starts = 0
        d.say("Run", window: 10) { starts += 1 }
        await finish(d)
        XCTAssertEqual(a.finished, ["Run"])
        XCTAssertEqual(a.playedAt.count, 1)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(a.releases, 0)
    }

    func testRetriesUntilAudioIsFree() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(0, 4)]
        d.say("Run", window: 10)
        await finish(d)
        XCTAssertEqual(a.finished, ["Run"])
        XCTAssertEqual(a.playedAt.first ?? 0, 4, accuracy: 0.6)
    }

    func testSaysItAgainWhenCutOff() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(1, 3)]
        var starts = 0
        d.say("Run", window: 10) { starts += 1 }
        await finish(d)
        XCTAssertEqual(a.finished, ["Run"])
        XCTAssertEqual(a.playedAt.count, 2)
        XCTAssertEqual(starts, 1)
    }

    func testGivesUpOnceTooOldAndReleasesAudio() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(0, 100)]
        d.say("Ten seconds.", window: 3)
        await finish(d)
        XCTAssertEqual(a.finished, [])
        XCTAssertLessThanOrEqual(a.clock, 3.5)
        XCTAssertEqual(a.releases, 1)
    }

    func testPhoneGivesUpBeforeTheWatchTakesOver() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(0, 2.2)]
        var starts = 0
        d.say("Run", window: 10, startWithin: 2) { starts += 1 }
        await finish(d)
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(a.finished, [])
        XCTAssertLessThan(a.clock, 2.5)
    }

    func testANewCueReplacesOneBeingRetried() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(0, 2)]
        d.say("Run", window: 10)
        for _ in 0..<5 { await Task.yield() }
        d.say("Walk", window: 10)
        await finish(d)
        XCTAssertEqual(a.finished, ["Walk"])
    }

    func testStartsAgainOnceAfterChangingRoute() async {
        let a = FakeAudio()
        var asked = 0
        let d = make(a) { asked += 1; a.stop(); return true }
        d.say("Run", window: 10)
        await finish(d)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(a.playedAt.count, 2)
        XCTAssertEqual(a.finished, ["Run"])
    }

    func testStopEndsRetrying() async {
        let a = FakeAudio(), d = make(a)
        a.blocked = [(0, 2)]
        d.say("Run", window: 10)
        d.stop()
        for _ in 0..<200 { await Task.yield() }
        XCTAssertFalse(d.isBusy)
        XCTAssertEqual(a.finished, [])
    }

    func testMessagesWorkWithOlderVersions() throws {
        // From an older watch: no id.
        guard case .cue("Run", nil, nil)? = LiveMessage(data: Data(#"{"cue":{"_0":"Run"}}"#.utf8)) else { return XCTFail() }
        // To an older phone, which reads only the text.
        let json = try JSONSerialization.jsonObject(with: LiveMessage.cue("Run", id: "x", basic: true).data) as? [String: [String: Any]]
        XCTAssertEqual(json?["cue"]?["_0"] as? String, "Run")
        guard case .cuePlaying("x")? = LiveMessage(data: LiveMessage.cuePlaying(id: "x").data) else { return XCTFail() }
        guard case .confirmsCues? = LiveMessage(data: LiveMessage.confirmsCues.data) else { return XCTFail() }
    }
}
