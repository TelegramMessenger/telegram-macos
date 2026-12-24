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

    func testTiltEasesTowardsThePointerAndBack() {
        let size = CGSize(width: 400, height: 200)
        var tilt = QrStudioTilt()
        tilt.point(at: CGPoint(x: 300, y: 0), in: size)
        tilt.step()
        XCTAssertEqual(tilt.value.x, -0.35 * 0.08, accuracy: 1e-9)
        XCTAssertEqual(tilt.value.y, 0.175 * 0.08, accuracy: 1e-9)
        for _ in 0 ..< 200 { tilt.step() }
        XCTAssertEqual(tilt.value.x, -0.35, accuracy: 1e-4)
        XCTAssertEqual(tilt.value.y, 0.175, accuracy: 1e-4)
        for outside in [nil, CGPoint(x: 400, y: 100), CGPoint(x: -1, y: 100), CGPoint(x: 100, y: 200)] {
            var leaving = tilt
            leaving.point(at: outside, in: size)
            for _ in 0 ..< 200 { leaving.step() }
            XCTAssertEqual(leaving.value.x, 0, accuracy: 1e-4)
            XCTAssertEqual(leaving.value.y, 0, accuracy: 1e-4)
        }
    }

    func testDragThrowsThePatternWithItsLastSpeed() {
        let pan = QrStudioPan()
        var drag = QrStudioDrag()
        drag.move(dx: 0, dy: 0, ended: false, at: 1, pan: pan)
        XCTAssertTrue(pan.isDragging)
        drag.move(dx: 10, dy: -20, ended: false, at: 1.1, pan: pan)
        XCTAssertEqual(pan.offset(at: 1.1).width, 10, accuracy: 0.001)
        drag.move(dx: 10, dy: -20, ended: true, at: 1.1, pan: pan)
        XCTAssertFalse(pan.isDragging)
        XCTAssertEqual(pan.offset(at: 30).width, 10 + 100 * 0.35, accuracy: 0.01)
        XCTAssertEqual(pan.offset(at: 30).height, -20 - 200 * 0.35, accuracy: 0.01)
        drag.move(dx: 5, dy: 0, ended: false, at: 30, pan: pan)
        drag.move(dx: 5, dy: 0, ended: true, at: 30, pan: pan)
        XCTAssertEqual(pan.offset(at: 60).width, 50, accuracy: 0.01)
    }

    func testReleasingTheButtonWhereTheDragStoppedKeepsItsSpeed() {
        for (pause, speed) in [(0.004, 100.0), (0.05, 100.0), (0.5, 0.0)] {
            let pan = QrStudioPan()
            var drag = QrStudioDrag()
            drag.move(dx: 0, dy: 0, ended: false, at: 1, pan: pan)
            drag.move(dx: 10, dy: 0, ended: false, at: 1.1, pan: pan)
            drag.move(dx: 10, dy: 0, ended: true, at: 1.1 + pause, pan: pan)
            XCTAssertEqual(pan.offset(at: 30).width, 10 + speed * 0.35, accuracy: 0.01, "released after \(pause) s")
        }
    }

    func testCardSitsAboveThePanelWithAndWithoutAUsername() {
        let screen = CGSize(width: 400, height: 740)
        for (username, height) in [(false, CGFloat(300)), (true, CGFloat(319))] {
            let size = QrStudioCardMetrics.cardSize(showsUsername: username)
            XCTAssertEqual(size, CGSize(width: 300, height: height))
            let card = QrStudioCardMetrics.cardRect(screen: screen, cardSize: size, showsUsername: username)
            XCTAssertEqual(card, CGRect(x: 50, y: 340.5 - height / 2, width: 300, height: height))
            let center = QrStudioCardMetrics.cardCenter(screen: screen, showsUsername: username)
            XCTAssertEqual(center, CGPoint(x: 200, y: 340.5))
        }
    }
}
