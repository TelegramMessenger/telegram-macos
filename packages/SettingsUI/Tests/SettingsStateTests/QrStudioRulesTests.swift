import SettingsState
import XCTest

final class QrStudioRulesTests: XCTestCase {
    func testNormalizedEmojiStripsVariationAndOptionalSkinTone() {
        XCTAssertEqual(qrStudioNormalizedEmoji("❤️"), "❤")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽"), "👍🏽")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽", removingSkinTone: true), "👍")
        XCTAssertEqual(qrStudioNormalizedEmoji("✨\u{FE0E}"), "✨")
    }

    func testPackFindsTheExactToneBeforeTheBareEmoji() {
        let pack = [qrStudioNormalizedEmoji("❤️"): "heart", "👍": "thumb", "👍🏽": "tone"]
        XCTAssertEqual(qrStudioEmoji("❤", in: pack), "heart")
        XCTAssertEqual(qrStudioEmoji("❤\u{FE0E}", in: pack), "heart")
        XCTAssertEqual(qrStudioEmoji("👍🏽", in: pack), "tone")
        XCTAssertEqual(qrStudioEmoji("👍🏿", in: pack), "thumb")
        XCTAssertNil(qrStudioEmoji("🦄", in: pack))
    }

    func testFrameStepKeepsThirtyFramesPerSecond() {
        XCTAssertEqual([1.0 / 60.0, 1.0 / 30.0, 1.0 / 24.0, 1.0 / 120.0, 0.0].map(qrStudioFrameStep), [2, 1, 1, 4, 1])
    }
}
