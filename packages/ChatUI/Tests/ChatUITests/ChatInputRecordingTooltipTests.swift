import AppKit
import LoomCore
import LoomUI
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatInputRecordingTooltipTests: XCTestCase {
    func testConvertTooltipFollowsTheAnchorAndRearmsAfterLeaving() throws {
        UITestBootstrap.install()
        let parent = Window(contentRect: NSRect(x: -10_000, y: -10_000, width: 280, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let overlay = ChatRecorderOverlayWindow(parent: parent)
        overlay.attach()
        defer {
            overlay.detach()
            overlay.close()
            parent.close()
        }

        let document = try XCTUnwrap(ChatInputDocumentKinds.document("chat.input.recording.overlay"))
        let content = try XCTUnwrap(overlay.contentView)
        let view = LoomView(document: document, frame: content.bounds, trust: .app)
        content.addSubview(view)
        let hidden: Value = .record(["on": .bool(false)])
        let convert: Value = .record([
            "on": .bool(true), "o": .int(1), "x": .int(180), "y": .int(130), "enabled": .bool(true),
            "label": .string("Convert to Text"), "role": .string("button"),
            "s": .record(["w": .int(40), "h": .int(40)])
        ])
        view.runtime.set("o", .record([
            "w": .double(Double(content.bounds.width)), "h": .double(Double(content.bounds.height)), "m": .int(0),
            "blob": hidden, "lock": hidden, "pause": hidden, "once": hidden, "tr": convert
        ]))
        view.updateNow()
        let control = try XCTUnwrap(view.element(id: "transcribe"))
        let frame = view.rect(of: control)
        let inside = CGPoint(x: frame.midX, y: frame.midY)
        let outside = CGPoint(x: frame.minX - 5, y: frame.midY)

        var presenter: LoomView? = view
        let handlerOwner = NSObject()
        for window in [parent, overlay] {
            window.set(mouseHandler: { [weak window] event in
                guard let window else { return .rejected }
                overlay.updateConvertTooltip(at: event.locationInWindow, from: window, presenter: presenter)
                return .invoked
            }, with: handlerOwner, for: .mouseMoved, priority: .modal)
        }
        defer {
            parent.removeAllHandlers(for: handlerOwner)
            overlay.removeAllHandlers(for: handlerOwner)
        }

        let originalSubviews = Set(content.subviews.map(ObjectIdentifier.init))
        func tooltipView() -> NSView? {
            content.subviews.first { !originalSubviews.contains(ObjectIdentifier($0)) }
        }
        func move(_ point: CGPoint, in window: Window) throws {
            let screenPoint = overlay.convertPoint(toScreen: view.convert(point, to: nil))
            let location = window.convertPoint(fromScreen: screenPoint)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            window.sendEvent(event)
        }
        func remove(_ tooltip: NSView) {
            overlay.removeAllHandlers(for: tooltip)
            tooltip.removeFromSuperview()
        }

        try move(outside, in: overlay)
        XCTAssertNil(tooltipView())
        try move(inside, in: parent)
        let first = try XCTUnwrap(tooltipView())
        XCTAssertEqual(first.frame.midX, view.convert(inside, to: content).x, accuracy: 0.5)
        remove(first)

        try move(inside, in: overlay)
        XCTAssertNil(tooltipView())
        try move(outside, in: overlay)
        try move(inside, in: overlay)
        remove(try XCTUnwrap(tooltipView()))

        presenter = nil
        try move(inside, in: overlay)
        XCTAssertNil(tooltipView())
    }
}
