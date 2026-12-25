#if canImport(AppKit)
import AppKit
#else
import Foundation
#endif
import LoomCore
import LoomUI
import PlatformServices
import SharedCore
import TelegramMedia
import XCTest
@testable import EntertainmentUI

final class StickerPreviewPlacementTests: XCTestCase {
    private func view(_ frame: NSRect) -> LoomView {
        LoomView(document: Document(nodes: [Node(kind: .spacer)]), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: frame, trust: .app)
    }

    func testThePreviewGrowsOutOfItsStickerWhereverTheWindowCountsFrom() {
        let content = view(NSRect(x: 0, y: 0, width: 400, height: 300))
        let sticker = view(content.isFlipped ? NSRect(x: 50, y: 200, width: 40, height: 30) : NSRect(x: 50, y: 70, width: 40, height: 30))
        content.addSubview(sticker)
        XCTAssertEqual(QuickPreviewPlayback.scaleSource(of: QuickPreviewAnchor(view: sticker), in: content), CGRect(x: 50, y: 200, width: 40, height: 30))
    }

    func testTheRuleIsTheSameForARectangleInsideTheSticker() {
        let content = view(NSRect(x: 0, y: 0, width: 400, height: 300))
        let sticker = view(content.isFlipped ? NSRect(x: 50, y: 200, width: 40, height: 30) : NSRect(x: 50, y: 70, width: 40, height: 30))
        content.addSubview(sticker)
        let anchor = QuickPreviewAnchor(view: sticker, rect: NSRect(x: 10, y: content.isFlipped ? 5 : 15, width: 20, height: 10))
        XCTAssertEqual(QuickPreviewPlayback.scaleSource(of: anchor, in: content), CGRect(x: 60, y: 205, width: 20, height: 10))
    }
}
