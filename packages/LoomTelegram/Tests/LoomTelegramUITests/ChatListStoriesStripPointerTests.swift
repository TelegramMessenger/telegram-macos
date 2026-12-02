import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
import LoomCompiler

final class ChatListStoriesStripPointerTests: XCTestCase {
    private func story(_ id: String, x: Double, y: Double, size: CGSize) -> Value {
        .record([
            "id": .string(id), "title": .string(id), "label": .string(id),
            "accessibilityValue": .string("Unread"), "nameColor": .string("text"),
            "x": .double(x), "y": .double(y), "width": .double(size.width), "height": .double(size.height),
            "opacity": .double(1), "z": .int(1), "avatar": .string("avatar:" + id),
            "avatarX": .double(3), "avatarY": .double(3), "avatarSize": .double(size.width - 6),
            "border": .double(1), "ring": .bool(true), "ringZ": .int(-1),
            "titleX": .double(4), "titleY": .double(size.width + 3),
            "badge": .string(""), "live": .string(""), "ringState": .string("ring:" + id),
        ])
    }

    private func makeView(expanded: Bool) throws -> (LoomView, NSScrollView, NSWindow) {
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packages.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.stories-strip.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let height: Double = expanded ? 70 : 30
        let size = CGSize(width: expanded ? 50 : 24, height: expanded ? 66 : 24)
        let stories = [
            story("mine", x: expanded ? 10 : 13, y: 2, size: size),
            story("peer", x: expanded ? 80 : 25, y: 2, size: size),
            story("channel", x: expanded ? 150 : 37, y: 2, size: size),
        ]
        let view = LoomView(document: document, context: context, initialState: [
            "stories": .list(stories), "stripWidth": .double(220), "stripHeight": .double(height),
            "progress": .double(expanded ? 1 : 0),
        ], frame: CGRect(x: 0, y: 0, width: 220, height: height), trust: .app)
        view.acceptsFocus = false
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 140, height: height))
        scroll.documentView = view
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        view.updateNow()
        return (view, scroll, window)
    }

    private func click(_ view: LoomView, at point: CGPoint, button: NSEvent.EventType = .leftMouseDown,
                       flags: NSEvent.ModifierFlags = []) throws {
        let window = try XCTUnwrap(view.window)
        let target = view.convert(point, to: nil)
        let clip = try XCTUnwrap(view.superview)
        let scroll = try XCTUnwrap(clip.superview)
        XCTAssertTrue(clip.hitTest(scroll.convert(target, from: nil)) === view)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: target, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        if button == .rightMouseDown {
            view.rightMouseDown(with: try mouse(button))
        } else {
            view.mouseDown(with: try mouse(button))
            view.mouseUp(with: try mouse(.leftMouseUp))
        }
    }

    func testExpandedStripRoutesPointerEventsAtTheVisibleCards() throws {
        let (view, scroll, window) = try makeView(expanded: true)
        defer { window.orderOut(nil) }
        var events: [String] = []
        view.onEmit = { event, values in events.append(event + ":" + (values.first?.asString ?? "")) }
        try click(view, at: CGPoint(x: 5, y: 27))
        try click(view, at: CGPoint(x: 65, y: 27))
        XCTAssertTrue(events.isEmpty)
        try click(view, at: CGPoint(x: 35, y: 27))
        try click(view, at: CGPoint(x: 105, y: 27), button: .rightMouseDown)
        try click(view, at: CGPoint(x: 105, y: 62), flags: .control)
        scroll.contentView.scroll(to: CGPoint(x: 80, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertEqual(scroll.documentVisibleRect.minX, 80)
        try click(view, at: CGPoint(x: 175, y: 27))
        try click(view, at: CGPoint(x: 175, y: 27), button: .rightMouseDown)
        XCTAssertEqual(events, ["open:mine", "menu:peer", "menu:peer", "open:channel", "menu:channel"])
    }

    func testCompactStripPrimaryClickRevealsWithoutOpeningACard() throws {
        let (view, _, window) = try makeView(expanded: false)
        defer { window.orderOut(nil) }
        var events: [String] = []
        view.onEmit = { event, _ in events.append(event) }
        let point = CGPoint(x: 35, y: 13)
        try click(view, at: point, button: .rightMouseDown)
        try click(view, at: point, flags: .control)
        XCTAssertTrue(events.isEmpty)
        try click(view, at: point)
        XCTAssertEqual(events, ["reveal"])
    }
}
