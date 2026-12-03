import AppKit
import InputDataUI
import LoomUI
import TGUIKit
import XCTest
@testable import PeerInfoUI

final class PeerInfoActionTileTests: XCTestCase {
    func testTileMeasuresTheTitleBeforeApplyingTheColumnWidth() throws {
        let icon = try makeIcon()
        let text = "Öffentliche Gruppe beitreten"
        let item = PeerInfoHeaderAction(text: text, color: .systemBlue, image: icon, animation: .menu_share,
                                        destruct: false, action: {}, subItems: nil, usesTopicLayout: true)
        let tile = try XCTUnwrap(item.topicItem)
        let lineHeight = TextSystem.singleLineHeight(for: .normal(.text))
        XCTAssertEqual(tile.size.width, 125)
        XCTAssertEqual(tile.titleSize.height, 2 * lineHeight)
        XCTAssertEqual(tile.size.height, icon.backingSize.height + 2 * lineHeight + 10)

        let titles = PeerInfoActionTitles()
        let images = PeerInfoLoomActionImages()
        for columnWidth: CGFloat in [95, 170] {
            let layout = PeerInfoLoomActionsLayout(columnWidth: columnWidth, inset: 20, height: tile.size.height,
                                                  ink: .black, tint: nil, tileFill: .white)
            let record = PeerInfoLoomActionsRecord.record([item], layout: layout, images: images, titles: titles, outset: 0)
            guard case let .record(fields) = record,
                  case let .record(button)? = fields["buttons"]?.asList?.first else {
                return XCTFail("Missing tile fields")
            }
            XCTAssertEqual(button["title"]?.asString, text)
            XCTAssertEqual(button["label"]?.asString, text)
            XCTAssertEqual(button["textW"]?.asDouble, Double(tile.titleSize.width))
            XCTAssertEqual(button["textH"]?.asDouble, Double(2 * lineHeight))
            XCTAssertEqual(button["textY"]?.asDouble, Double(tile.size.height - tile.titleSize.height - 11))
            XCTAssertEqual(button["iconX"]?.asDouble, Double(round((columnWidth - icon.backingSize.width) / 2)))
        }
    }

    func testTileEnvironmentRegistersItsOwnFontStyle() {
        let body = NSFont.systemFont(ofSize: 17, weight: .semibold)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.theme.nativeFonts["body"] = body
        PeerInfoPageHeaderActions.registerFonts(in: &context)
        XCTAssertEqual(context.theme.nativeFonts["peerActionTile"], NSFont.normal(.text))
        XCTAssertEqual(context.theme.nativeFonts["body"], body)
    }

    func testShortAndEmptyTileTitlesKeepTheExpectedHeight() throws {
        let icon = try makeIcon()
        let singleLine = ActionItem(text: "Mute", color: .systemBlue, image: icon, animation: .menu_mute, action: {})
        let empty = ActionItem(text: "", color: .systemBlue, image: icon, animation: .menu_mute, action: {})
        let expectedLineHeight = TextSystem.singleLineHeight(for: .normal(.text))
        XCTAssertGreaterThan(singleLine.titleSize.width, 0)
        XCTAssertEqual(singleLine.titleSize.height, expectedLineHeight)
        XCTAssertEqual(singleLine.size.height - empty.size.height, expectedLineHeight)
        XCTAssertEqual(empty.titleSize, .zero)
    }

    private func makeIcon() throws -> CGImage {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(canvas.makeImage())
    }
}
