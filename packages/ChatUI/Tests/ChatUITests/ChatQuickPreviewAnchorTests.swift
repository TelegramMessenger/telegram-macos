import Foundation
import LoomUI
import PlatformServices
import TelegramMedia
import XCTest
@testable import ChatUI

final class ChatQuickPreviewAnchorTests: XCTestCase {
    private final class FlippedView: LoomPlatformView {
        override var isFlipped: Bool { true }
        #if canImport(AppKit)
        override var acceptsFirstResponder: Bool { true }
        #endif
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testDrawnRectangleMatchesHiddenViewForScaleInAndScaleBack() {
        let window = UITestBootstrap.window(size: CGSize(width: 320, height: 440), deferred: false)
        defer { window.close() }
        let content = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 320, height: 440))
        window.mount(content)
        let viewport = FlippedView(frame: CGRect(x: 34, y: 53, width: 280, height: 360))
        let background = FlippedView(frame: CGRect(x: 17, y: 31, width: 261, height: 395))
        let host: PlatformHost = content
        host.attachSlot(background, below: nil)
        host.attachSlot(viewport, below: background)
        XCTAssertTrue(content.subviews.first === viewport)
        XCTAssertTrue(viewport.hostWindow === window)
        XCTAssertTrue(window.makeFirstResponder(viewport))
        XCTAssertTrue(window.hasFocus(in: host))
        XCTAssertTrue(window.hasFocus(in: viewport))
        XCTAssertFalse(window.hasFocus(in: background))
        #if canImport(AppKit)
        viewport.setBoundsOrigin(CGPoint(x: 9, y: 20))
        background.setBoundsOrigin(CGPoint(x: 2, y: 8))
        #endif

        for frame in [CGRect(x: 37, y: 81, width: 93, height: 51), CGRect(x: 15, y: 240, width: 151, height: 37)] {
            let anchor = QuickPreviewAnchor(view: viewport, rect: frame)
            let hidden = FlippedView(frame: frame)
            hidden.isHidden = true
            viewport.addSubview(hidden)
            var previousScaleIn = hidden.convert(hidden.bounds, to: nil)
            previousScaleIn.origin.y = content.frame.maxY - previousScaleIn.maxY
            var scaleIn = anchor.rect()
            scaleIn.origin.y = content.frame.maxY - scaleIn.maxY
            XCTAssertEqual(scaleIn, previousScaleIn)
            XCTAssertEqual(anchor.rect(in: background), hidden.convert(hidden.bounds, to: background))
            hidden.removeFromSuperview()
            XCTAssertTrue(viewport.subviews.isEmpty)
        }
    }

    func testAnchorUsesCurrentViewBounds() {
        let root = FlippedView(frame: CGRect(x: 0, y: 0, width: 320, height: 440))
        let image = LoomPlatformView(frame: CGRect(x: 50, y: 110, width: 90, height: 44))
        root.addSubview(image)

        let anchor = QuickPreviewAnchor(view: image)
        XCTAssertEqual(anchor.rect(in: root), image.convert(image.bounds, to: root))
        image.frame.size = CGSize(width: 120, height: 65)
        XCTAssertEqual(anchor.rect(in: root), image.convert(image.bounds, to: root))
    }
}
