import LoomUI; import PlatformServices; import LoomSignalBridge
@testable import ChatUI

final class ChatCompactChromeAndMenuTests: ChatUITestCase {
    func testCallCardArrowPlacement() {
        XCTAssertEqual(ChatCompactCallCard.arrowY(containerHeight: 36, arrowHeight: 10), 22)
    }

    func testRichBodyStrokesOnlyDomainLinks() throws {
        let text = ChatTextSpans("mono abc def and #tag", color: .white, font: .systemFont(ofSize: 13),
                                 styles: [(NSRange(location: 17, length: 4), PlatformColor(0x007aff), nil, "#tag")])
        for isDomain in [false, true] {
            let body = try XCTUnwrap(ChatHostSelectableText(text, width: 300, mode: .textView, interactions: TextViewInteractions(isDomainLink: { _, _ in isDomain }),
                                                           mayItems: false, alwaysStaticItems: true, selectText: PlatformColor(0x0000ff), strokeLinks: true, spoilerColor: PlatformColor(white: 0.5, alpha: 1)))
            XCTAssertEqual(body.host.backgroundFills.isEmpty, !isDomain)
        }
    }

    func testAlbumMenuHitTestingCoversTilesMarginsAndOutsideFallback() {
        let tiles = [CGRect(x: 0, y: 0, width: 100, height: 80), CGRect(x: 102, y: 0, width: 100, height: 80)]
        let cases: [(CGPoint, Int?, Int, Bool)] = [
            (CGPoint(x: 50, y: 40), 1, 0, false),
            (CGPoint(x: 152, y: 40), 1, 1, false),
            (CGPoint(x: -19, y: 40), 1, 0, false),
            (CGPoint(x: 101, y: 40), 1, 0, false),
            (CGPoint(x: 102, y: 40), 1, 1, false),
            (CGPoint(x: 110, y: 40), 1, 1, false),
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
