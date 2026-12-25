import Foundation
import ChatCompactRows
import ChatModeTypes
import InlineStickerLayer
import InputView
import Colors
import XCTest
@testable import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge
@testable import ChatUI

final class ChatCompactChromeAndMenuTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testCallCardArrowAndStickerStampDeliveryPlacement() throws {
        XCTAssertEqual(ChatCompactCallCard.arrowY(containerHeight: 36, arrowHeight: 10), 22)

        let failedStamp = ChatCompactStickerStamp(date: CGSize(width: 44, height: 12), state: nil, read: nil, stateIsEnd: true, overlay: true,
                                                  hasEffect: false, rightLead: 0, failed: CGSize(width: 14, height: 14))
        XCTAssertLessThan(try XCTUnwrap(failedStamp.failed).maxX, try XCTUnwrap(failedStamp.date).minX)

        let sendingStamp = ChatCompactStickerStamp(date: CGSize(width: 44, height: 12), state: nil, read: nil, stateIsEnd: true, overlay: true,
                                                   hasEffect: false, rightLead: 0, sending: true)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(sendingStamp.sending).minX, try XCTUnwrap(sendingStamp.date).maxX)
    }

    func testRichBodyStrokesOnlyDomainLinks() throws {
        let text = ChatTextSpans("mono abc def and #tag", color: .white, font: .systemFont(ofSize: 13),
                                 styles: [(NSRange(location: 17, length: 4), PlatformColor(0x007aff), nil, "#tag")])
        for isDomain in [false, true] {
            let body = try XCTUnwrap(ChatCompactRichBody(text, width: 300, selectText: PlatformColor(0x0000ff), strokeLinks: true, mayItems: false, spoilerColor: PlatformColor(white: 0.5, alpha: 1),
                                                         spoilerRevealed: false, interactions: TextViewInteractions(isDomainLink: { _, _ in isDomain })))
            XCTAssertEqual(body.host.backgroundFills.isEmpty, !isDomain)
        }
    }

    func testAlbumMenuHitTestingCoversTilesMarginsAndOutsideFallback() {
        let tiles = [CGRect(x: 0, y: 0, width: 100, height: 80), CGRect(x: 102, y: 0, width: 100, height: 80)]
        let cases: [(CGPoint, Int?, Int, Bool)] = [
            (CGPoint(x: 50, y: 40), 1, 0, false),
            (CGPoint(x: 152, y: 40), 1, 1, false),
            (CGPoint(x: -19, y: 40), 1, 0, false),
            (CGPoint(x: 110, y: 40), 1, 0, false),
            (CGPoint(x: 221, y: 40), 1, 1, false),
            (CGPoint(x: 50, y: 81), 1, 1, true),
            (CGPoint(x: 50, y: 100), 1, 1, true),
            (CGPoint(x: 223, y: 40), 1, 1, true),
            (CGPoint(x: 50, y: 100), nil, 0, true)
        ]
        for (point, captionIndex, expectedIndex, expectedGroup) in cases {
            let target = ChatCompactMediaItem.albumMenuTarget(at: point, tileFrames: tiles, captionIndex: captionIndex)
            XCTAssertEqual(target.index, expectedIndex, "\(point)")
            XCTAssertEqual(target.useGroupIfNeeded, expectedGroup, "\(point)")
        }
    }
}
