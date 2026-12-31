import Foundation
import QrStudioModel
import XCTest

final class QrStudioSessionTests: XCTestCase {
    func testNormalizedEmojiStripsVariationAndOptionalSkinTone() {
        XCTAssertEqual(qrStudioNormalizedEmoji("❤️"), "❤")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽"), "👍🏽")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽", removingSkinTone: true), "👍")
        XCTAssertEqual(qrStudioNormalizedEmoji("✨\u{FE0E}"), "✨")
    }

    func testNamesFindTheExactToneBeforeTheBareEmoji() {
        let names = QrStudioEmojiNames(["❤️", "👍", "👍🏽"])
        XCTAssertEqual(names["❤"], "❤️")
        XCTAssertEqual(names["👍🏽"], "👍🏽")
        XCTAssertEqual(names["👍🏿"], "👍")
        XCTAssertNil(names["🦄"])
    }

    func testSelectionNumbersCustomAndUnicodeEmojiInOrder() {
        let selection = QrStudioEmojiSelection([(7, nil), (1, "❤️"), (2, "❤"), (9, nil)])
        XCTAssertEqual(selection.fileIds, [7: 1, 9: 4])
        XCTAssertEqual(selection.unicode, ["❤️": 2, "❤": 2])
        XCTAssertEqual(QrStudioEmojiSelection([]), QrStudioEmojiSelection([]))
    }

    func testPaletteKeys() {
        XCTAssertEqual(QrStudioPaletteId(key: "b:12"), .backdrop(12))
        XCTAssertEqual(QrStudioPaletteId(key: "c:-3"), .color(-3))
        for key in ["", "b", "b:", "x:1", "b:one", "b:99999999999"] { XCTAssertNil(QrStudioPaletteId(key: key), key) }
        XCTAssertEqual(QrStudioColor(rgb: 0x0a_bcff).hex, "#0abcff")
    }
}
