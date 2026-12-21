import AppKit
import ChatCompactRows
import ChatModeTypes
import InlineStickerLayer
import InputView
import XCTest
@testable import LoomNative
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
                                 styles: [(NSRange(location: 17, length: 4), .systemBlue, nil, "#tag")])
        for isDomain in [false, true] {
            let body = try XCTUnwrap(ChatCompactRichBody(text, width: 300, selectText: .blue, strokeLinks: true, mayItems: false, spoilerColor: .gray,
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

    func testEventLogServiceMenuItemsAndNameLinkOpening() {
        func layout(_ string: String) -> TelegramTextLayout { TelegramTextLayout(NSAttributedString(string: string), width: 300) }
        func moderation(_ titles: [String]) -> [ContextMenuItem] { titles.map { ContextMenuItem($0, handler: {}) } }
        func titles(_ items: [ContextMenuItem]) -> [String] { items.map { $0.isSeparatorItem ? "-" : $0.title } }

        let copyOnly = ChatCompactEventLogServiceItem.menuItems(layout: layout("Admin edited message:"), point: NSMakePoint(5, 5), window: nil, moderation: [])
        XCTAssertEqual(copyOnly.count, 1)
        XCTAssertFalse(copyOnly[0].isSeparatorItem)

        let withMod = ChatCompactEventLogServiceItem.menuItems(layout: layout("Admin banned User"), point: nil, window: nil, moderation: moderation(["Ban", "Restrict"]))
        XCTAssertEqual(titles(withMod).dropFirst(), ["-", "Ban", "Restrict"])

        let emptyText = ChatCompactEventLogServiceItem.menuItems(layout: layout(""), point: nil, window: nil, moderation: moderation(["Ban"]))
        XCTAssertEqual(titles(emptyText), ["Ban"])

        XCTAssertTrue(ChatCompactEventLogServiceItem.menuItems(layout: nil, point: nil, window: nil, moderation: []).isEmpty)

        let translatable = layout("Admin edited message:")
        translatable.interactions.translate = { _, _ in ContextMenuItem("Translate", handler: {}) }
        let window = Window(contentRect: NSRect(x: -10_000, y: -10_000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        let withTranslate = ChatCompactEventLogServiceItem.menuItems(layout: translatable, point: NSMakePoint(5, 5), window: window, moderation: moderation(["Ban"]))
        XCTAssertEqual(titles(withTranslate).dropFirst(), ["Translate", "-", "Ban"])

        let attributed = NSMutableAttributedString(string: "Admin edited message:", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        attributed.add(link: "peer:42", for: NSRange(location: 0, length: 5), color: .blue)
        var opened: [String] = []
        let linked = TelegramTextLayout(attributed, width: 300).selectable(interactions: TextViewInteractions(processURL: { opened.append(String(describing: $0)) }))
        XCTAssertTrue(ChatCompactEventLogServiceItem.openLink(layout: linked, point: NSMakePoint(8, linked.layoutSize.height / 2)))
        XCTAssertEqual(opened, ["peer:42"])
        opened.removeAll()
        XCTAssertFalse(ChatCompactEventLogServiceItem.openLink(layout: linked, point: NSMakePoint(linked.layoutSize.width - 2, linked.layoutSize.height / 2)))
        XCTAssertTrue(opened.isEmpty)
    }
}
