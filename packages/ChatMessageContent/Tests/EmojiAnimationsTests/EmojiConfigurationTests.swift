import Foundation
import TelegramCore
import XCTest
@testable import EmojiAnimations

final class EmojiConfigurationTests: XCTestCase {
    private func configuration(_ values: [String: JSON]) -> AppConfiguration {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(values)
        return configuration
    }

    private func confetti(_ frame: JSON?, _ value: JSON?) -> InteractiveEmojiConfetti? {
        var entry: [String: JSON] = [:]
        entry["frame_start"] = frame
        entry["value"] = value
        return InteractiveEmojiConfiguration.with(appConfiguration: configuration([
            "emojies_send_dice": .array([.string("🎲")]), "emojies_send_dice_success": .dictionary(["🎲": .dictionary(entry)]),
        ])).playConfetti("🎲")
    }

    func testDiceEmojiLoseTheirColorMark() {
        let value = InteractiveEmojiConfiguration.with(appConfiguration: configuration(["emojies_send_dice": .array([.string("🎲"), .string("❤\u{fe0f}")])]))
        XCTAssertEqual(value.emojis, ["🎲", "❤"])
        XCTAssertNil(value.playConfetti("🎲"))
    }

    func testAMissingOrWrongDiceListGivesTheDefault() {
        for values: [String: JSON] in [[:], ["emojies_send_dice": .string("🎲")], ["emojies_send_dice": .array([.string("🎲"), .number(1)])]] {
            XCTAssertEqual(InteractiveEmojiConfiguration.with(appConfiguration: configuration(values)), .defaultValue)
        }
        XCTAssertEqual(InteractiveEmojiConfiguration.with(appConfiguration: .defaultValue), .defaultValue)
    }

    func testConfettiNeedsAFrameAndAValueThatFit() {
        XCTAssertEqual(confetti(.number(62), .number(6)), InteractiveEmojiConfetti(playAt: 62, value: 6))
        XCTAssertEqual(confetti(.number(62.9), .number(-1.5)), InteractiveEmojiConfetti(playAt: 62, value: -1))
        XCTAssertNil(confetti(.number(62), nil))
        XCTAssertNil(confetti(.string("62"), .number(6)))
        XCTAssertNil(confetti(.number(3_000_000_000), .number(6)))
        XCTAssertNil(confetti(.number(62), .number(-.infinity)))
        XCTAssertNil(confetti(.number(.nan), .number(6)))
    }

    func testSoundsReadTheUrlSafeReferenceAndSkipBrokenEntries() throws {
        func sound(_ id: String, _ hash: String, _ reference: String) -> JSON {
            return .dictionary(["id": .string(id), "access_hash": .string(hash), "file_reference_base64": .string(reference)])
        }
        let sounds = EmojiesSoundConfiguration.with(appConfiguration: configuration(["emojies_sounds": .dictionary([
            "🎃": sound("11", "-22", "-_8"), "a": sound("x", "1", "AA"), "b": sound("1", "x", "AA"), "c": sound("1", "1", "é"), "d": sound("1", "1", "A"),
            "e": .dictionary(["id": .string("1"), "access_hash": .string("1")]), "f": .dictionary(["id": .number(1)]), "g": .string("1"),
        ])])).sounds
        XCTAssertEqual(Array(sounds.keys), ["🎃"])
        let resource = try XCTUnwrap(sounds["🎃"]?.resource as? CloudDocumentMediaResource)
        XCTAssertEqual(resource.fileId, 11)
        XCTAssertEqual(resource.accessHash, -22)
        XCTAssertEqual(resource.fileReference, Data([0xfb, 0xff]))
        XCTAssertEqual(EmojiesSoundConfiguration.with(appConfiguration: configuration(["emojies_sounds": .array([])])), .defaultValue)
    }
}
