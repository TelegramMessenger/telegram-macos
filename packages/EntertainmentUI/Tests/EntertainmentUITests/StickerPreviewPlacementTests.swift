#if canImport(AppKit)
import AppKit
#else
import Foundation
#endif
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import SharedCore
import TelegramMedia
import XCTest
@testable import EntertainmentUI

final class StickerPreviewPlacementTests: XCTestCase {
    private func cellPage(_ id: String, _ cells: [(id: String, image: String)]) throws -> LoomApplicationPage {
        let media = cells.map { "Media(\"\($0.image)\").id(\"\($0.id)\").frame(width: 60, height: 30)" }.joined(separator: "\n")
        return LoomApplicationPage(id: id, document: try LoomCompiler.compile("VStack {\n\(media)\n}"), context: LoomUIContext(theme: .light, localize: { $0 }),
                                   initialState: [:], frame: CGRect(x: 0, y: 0, width: 200, height: 90), trust: .app)
    }

    func testThePreviewGrowsOutOfItsStickerWhereverTheWindowCountsFrom() {
        let content = LoomPlatformView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let sticker = LoomPlatformView(frame: content.isFlipped ? NSRect(x: 50, y: 200, width: 40, height: 30) : NSRect(x: 50, y: 70, width: 40, height: 30))
        content.addSubview(sticker)
        XCTAssertEqual(QuickPreviewPlayback.scaleSource(of: QuickPreviewAnchor(view: sticker), in: content), CGRect(x: 50, y: 200, width: 40, height: 30))
    }

    func testAHeldStickerIsFoundUnderThePointer() throws {
        let app = try cellPage("grid", ["1", "2"].map { name in ("cell.saved." + name, "gif" + name) })
        let page = try XCTUnwrap(app.platformView)
        app.startSources()
        page.updateNow()
        let rect = try XCTUnwrap(page.pageRect(id: "cell.saved.2")), point = page.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        XCTAssertEqual(PickerPressPreview(view: page, picker: .grid) { _ in nil }.media(at: point), "stickerPanel:c:saved:2")
        XCTAssertNil(PickerPressPreview(view: page, picker: .grid) { _ in nil }.media(at: page.convert(CGPoint(x: rect.midX, y: rect.maxY + 200), to: nil)))
    }

    func testAHeldEmojiIsFoundByItsPictureOrItsCell() throws {
        let app = try cellPage("emoji", ["emojiesFile:0_1:0", "a.reactions_popular.0_2"].map { name in (name, "frames:1:loop") })
        let page = try XCTUnwrap(app.platformView), preview = PickerPressPreview(view: page, picker: .emoji) { _ in nil }
        app.startSources()
        page.updateNow()
        let found = try ["emojiesFile:0_1:0", "a.reactions_popular.0_2"].map { id -> String? in
            let rect = try XCTUnwrap(page.pageRect(id: id))
            return preview.media(at: page.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil))
        }
        XCTAssertEqual(found, ["emojiesFile:0_1:0", "emojiesFile:0_2:0"])
    }

    func testAHeldStickerOfASetIsFoundOnADirectPage() throws {
        let app = try cellPage("set", ["1", "2"].map { name in ("packFile:7/" + name, "still" + name) })
        let page = try XCTUnwrap(app.platformView)
        XCTAssertNil(app.view)
        app.startSources()
        page.updateNow()
        let rect = try XCTUnwrap(page.pageRect(id: "packFile:7/2")), preview = PickerPressPreview(view: page, picker: .pack) { _ in nil }
        XCTAssertEqual(preview.media(at: page.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)), "packFile:7/2")
        XCTAssertNil(preview.media(at: page.convert(CGPoint(x: rect.midX, y: rect.maxY + 200), to: nil)))
    }

    func testTheRuleIsTheSameForARectangleInsideTheSticker() {
        let content = LoomPlatformView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let sticker = LoomPlatformView(frame: content.isFlipped ? NSRect(x: 50, y: 200, width: 40, height: 30) : NSRect(x: 50, y: 70, width: 40, height: 30))
        content.addSubview(sticker)
        let anchor = QuickPreviewAnchor(view: sticker, rect: NSRect(x: 10, y: content.isFlipped ? 5 : 15, width: 20, height: 10))
        XCTAssertEqual(QuickPreviewPlayback.scaleSource(of: anchor, in: content), CGRect(x: 60, y: 205, width: 20, height: 10))
    }
}
