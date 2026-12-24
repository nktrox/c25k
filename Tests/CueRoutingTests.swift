import AVFAudio
import XCTest
@testable import C25K

final class CueRoutingTests: XCTestCase {
    private let speaker = AVAudioSession.Port.builtInSpeaker.rawValue
    private let airPods = AVAudioSession.Port.bluetoothA2DP.rawValue

    func testSpeakerNameMatchesTheSystemOne() {
        XCTAssertEqual(CueRouting.speaker, speaker)
    }

    func testCuesStayWithMusicOnTheWatch() {
        XCTAssertFalse(CueRouting.speakOnPhone(output: .auto, startedFromPhone: true, musicOnWatch: true))
        XCTAssertTrue(CueRouting.speakOnPhone(output: .auto, startedFromPhone: true, musicOnWatch: false))
        for music in [true, false] {
            XCTAssertFalse(CueRouting.speakOnPhone(output: .auto, startedFromPhone: false, musicOnWatch: music))
            XCTAssertTrue(CueRouting.speakOnPhone(output: .phone, startedFromPhone: true, musicOnWatch: music), "chosen by hand")
            XCTAssertFalse(CueRouting.speakOnPhone(output: .watch, startedFromPhone: true, musicOnWatch: music))
        }
    }

    func testThePhoneOnlySpeaksIntoHeadphonesUnlessChosen() {
        let receiver = AVAudioSession.Port.builtInReceiver.rawValue
        XCTAssertEqual(CueRouting.receiver, receiver)
        for builtIn in [speaker, receiver] {
            XCTAssertFalse(CueRouting.phoneSpeaks(output: .auto, outputs: [builtIn]))
            XCTAssertTrue(CueRouting.phoneSpeaks(output: .phone, outputs: [builtIn]), "chosen by hand")
        }
        for port in [AVAudioSession.Port.bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio, .carAudio] {
            XCTAssertTrue(CueRouting.phoneSpeaks(output: .auto, outputs: [port.rawValue]))
        }
        XCTAssertTrue(CueRouting.phoneSpeaks(output: .auto, outputs: []), "unknown")
    }

    func testADeclinedCueSurvivesTheTripToTheWatch() {
        guard case .cueDeclined(let id)? = LiveMessage(data: LiveMessage.cueDeclined(id: "a").data) else { return XCTFail() }
        XCTAssertEqual(id, "a")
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
