import XCTest
@testable import HarnessCore

final class DictationSilenceTests: XCTestCase {
    func testAnUnmutedOutputIsMutedAndAnAlreadyQuietOneIsLeftAlone() {
        XCTAssertEqual(DictationSilence.plan(muted: false, volume: 0.6, device: "built-in"), DictationSilence(device: "built-in", kind: .mute))
        XCTAssertNil(DictationSilence.plan(muted: true, volume: 0.6, device: "built-in"))
        XCTAssertEqual(DictationSilence.plan(muted: nil, volume: 0.6, device: "hdmi"), DictationSilence(device: "hdmi", kind: .volume, volume: 0.6))
        XCTAssertNil(DictationSilence.plan(muted: nil, volume: 0, device: "hdmi"))
        XCTAssertNil(DictationSilence.plan(muted: nil, volume: nil, device: "digital"))
    }

    func testOnlyASilenceStillInPlaceIsUndoneSoTheUsersOwnChangeStays() {
        let mute = DictationSilence(device: "built-in", kind: .mute)
        XCTAssertTrue(mute.stillOurs(muted: true, volume: 0.5))
        XCTAssertFalse(mute.stillOurs(muted: false, volume: 0.5))
        XCTAssertFalse(mute.stillOurs(muted: nil, volume: nil))
        let volume = DictationSilence(device: "hdmi", kind: .volume, volume: 0.7)
        XCTAssertTrue(volume.stillOurs(muted: nil, volume: 0))
        XCTAssertFalse(volume.stillOurs(muted: nil, volume: 0.3))
    }

    func testTheSettingIsOffUntilTurnedOnAndSurvivesARoundTrip() throws {
        XCTAssertFalse(DictationSettings().muteOtherAudio)
        var settings = DictationSettings()
        settings.muteOtherAudio = true
        let decoded = try JSONDecoder().decode(DictationSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(decoded.muteOtherAudio)
        let saved = DictationSilence(device: "built-in", kind: .volume, volume: 0.4)
        XCTAssertEqual(try JSONDecoder().decode(DictationSilence.self, from: JSONEncoder().encode(saved)), saved)
    }
}
