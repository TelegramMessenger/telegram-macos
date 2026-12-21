import AppKit
import XCTest
@testable import HTMLBubbles

final class WidgetPassivePreviewTests: NovaTestCase {
    func testGuestBoundsFollowTheViewportAndPointerPassesThrough() throws {
        _ = NSApplication.shared
        let surface = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 250))
        let state = HTMLBubbleState(html: "<p>preview</p>", outgoing: false, engine: .twidget, selfContained: true)
        state.widgetPreview = true
        let appearance = HTMLBubbleAppearance(key: "passive-preview", css: "", dark: false, incoming: true)
        let preview = try XCTUnwrap(HTMLPassivePreview(state: state, appearance: appearance))
        surface.addSubview(preview.view)
        let content = CGSize(width: 400, height: 600)

        preview.update(displaySize: CGSize(width: 160, height: 240), viewport: content)

        XCTAssertEqual(preview.view.bounds.size, content)
        XCTAssertEqual(preview.view.frame.size, CGSize(width: 160, height: 240))
        XCTAssertTrue(surface.hitTest(NSPoint(x: 17, y: 17)) === surface)
        XCTAssertFalse(preview.view.acceptsFirstResponder)
        XCTAssertTrue(state.twidgetHostChangedOwner === preview)
        XCTAssertNil(HTMLPassivePreview(state: state, appearance: appearance))
    }
}
