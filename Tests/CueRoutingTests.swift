import AVFAudio
import XCTest
@testable import C25K

final class CueRoutingTests: XCTestCase {
    private let speaker = AVAudioSession.Port.builtInSpeaker.rawValue
    private let airPods = AVAudioSession.Port.bluetoothA2DP.rawValue

    func testSpeakerNameMatchesTheSystemOne() {
        XCTAssertEqual(CueRouting.speaker, speaker)
    }

    func testSwitchesWhenACueHitsTheSpeakerWhileMusicPlays() {
        XCTAssertTrue(CueRouting.shouldSwitch(outputs: [speaker], otherAudioPlaying: true))
    }

    func testStaysWhenTheCueReachedTheHeadphones() {
        XCTAssertFalse(CueRouting.shouldSwitch(outputs: [airPods], otherAudioPlaying: true))
        XCTAssertFalse(CueRouting.shouldSwitch(outputs: [airPods, speaker], otherAudioPlaying: true))
    }

    func testStaysWithoutMusicSinceThereMayBeNoHeadphones() {
        XCTAssertFalse(CueRouting.shouldSwitch(outputs: [speaker], otherAudioPlaying: false))
    }

    func testStaysWhenTheRouteIsUnknown() {
        XCTAssertFalse(CueRouting.shouldSwitch(outputs: [], otherAudioPlaying: true))
    }

    func testNextRunStartsInLongFormOnlyIfNeededBeforeAndMusicIsOn() {
        XCTAssertTrue(CueRouting.startLongForm(remembered: true, otherAudioPlaying: true))
        XCTAssertFalse(CueRouting.startLongForm(remembered: true, otherAudioPlaying: false), "no picker without headphones")
        XCTAssertFalse(CueRouting.startLongForm(remembered: false, otherAudioPlaying: true))
    }

    func testTheOldSettingStillRoundTripsFor11() throws {
        var s = Settings()
        s.audioRoute = .headphones
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.audioRoute, .headphones)
    }
}
