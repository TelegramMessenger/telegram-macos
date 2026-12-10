import XCTest
@testable import DiceCache

final class AnimatedEmojiVariantTests: XCTestCase {
    func testExactKeyWinsOverOtherVariants() {
        XCTAssertEqual(DiceCache.matchingAnimatedEmojiKey("❤\u{FE0F}", in: ["❤", "❤\u{FE0F}", "❤\u{FE0E}"]), "❤\u{FE0F}")
    }

    func testUnqualifiedKeyWinsOverAnotherPresentationVariant() {
        XCTAssertEqual(DiceCache.matchingAnimatedEmojiKey("❤\u{FE0F}", in: ["❤", "❤\u{FE0E}"]), "❤")
    }

    func testFallsBackToAnAvailableVariantAndIgnoresUnrelatedKeys() {
        XCTAssertEqual(DiceCache.matchingAnimatedEmojiKey("❤\u{FE0F}", in: ["❤\u{FE0E}", "⭐"]), "❤\u{FE0E}")
        XCTAssertNil(DiceCache.matchingAnimatedEmojiKey("❤\u{FE0F}", in: ["⭐"]))
    }
}
