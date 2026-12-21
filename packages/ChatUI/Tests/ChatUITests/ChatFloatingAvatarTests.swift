import AppKit
import XCTest
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI

final class ChatFloatingAvatarTests: XCTestCase {
    func testPinnedAndScrollLayerAvatarsHitTestingAccessibilityAndTransfer() throws {
        UITestBootstrap.install()
        let frame = NSRect(x: 0, y: 0, width: 240, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let container = FlippableView(frame: frame)
        window.contentView = container
        let pinned = try XCTUnwrap(ChatFloatingAvatarSurface(frame: frame))
        container.addSubview(pinned.view)

        let node = ChatFloatingAvatarNode(), layer = node.layer
        node.accessibilityLabel = "Alice"; node.toolTip = "Alice"
        let first = NSRect(x: 12, y: 74, width: 36, height: 36)
        pinned.place([.init(node: node, frame: first)])
        XCTAssertTrue(node.layer === layer && layer.superlayer != nil && node.surface === pinned)
        let element = try XCTUnwrap(pinned.view.element(id: node.source))
        XCTAssertEqual(pinned.view.rect(of: element), first)
        let center = pinned.view.convert(NSPoint(x: first.midX, y: first.midY), to: container)
        XCTAssertTrue(pinned.view.hitTest(center) === pinned.view && pinned.view.hitTest(pinned.view.convert(NSPoint(x: 2, y: 2), to: container)) == nil)

        let blank = NSRect(x: 0, y: 0, width: 10, height: 10)
        let lowerButton = NSButton(frame: pinned.view.convert(blank, to: container))
        lowerButton.title = "Below"
        container.addSubview(lowerButton, positioned: .below, relativeTo: pinned.view)
        let blankScreen = window.convertPoint(toScreen: pinned.view.convert(NSPoint(x: blank.midX, y: blank.midY), to: nil))
        let lowerHit = try XCTUnwrap(lowerButton.accessibilityHitTest(blankScreen))
        let pinnedHit = try XCTUnwrap(pinned.view.accessibilityHitTest(blankScreen))
        XCTAssertTrue(lowerHit as AnyObject === pinnedHit as AnyObject)
        let screen = window.convertPoint(toScreen: pinned.view.convert(NSPoint(x: first.midX, y: first.midY), to: nil))
        let ax = try XCTUnwrap(pinned.view.accessibilityHitTest(screen) as? NSAccessibilityProtocol)
        XCTAssertTrue(ax.accessibilityLabel() == "Alice" && ax.accessibilityRole() == .button && !ax.accessibilityPerformPress() && !ax.accessibilityPerformShowMenu())

        let next = NSRect(x: 178, y: 96, width: 36, height: 36)
        pinned.place([.init(node: node, frame: next)])
        XCTAssertTrue(pinned.view.element(id: node.source) === element && pinned.view.rect(of: element) == next && pinned.view.hitTest(center) == nil)
        pinned.detach(node)
        XCTAssertTrue(layer.superlayer == nil && node.surface == nil)

        let scroll = CALayer(); scroll.anchorPoint = .zero; scroll.position.y = -4_000
        try XCTUnwrap(container.layer).addSublayer(scroll)
        let content = try XCTUnwrap(ChatFloatingAvatarSurface(frame: frame, contentLayer: scroll))
        container.addSubview(content.view, positioned: .below, relativeTo: pinned.view)
        func viewportHit(_ pt: NSPoint) -> NSView? { container.hitTest(container.convert(pt, to: container.superview)) }
        let placed = NSRect(x: 12, y: 4_074, width: 36, height: 36)
        content.place([.init(node: node, frame: placed)])
        let scrollEl = try XCTUnwrap(content.view.element(id: node.source))
        let f0 = placed.offsetBy(dx: 0, dy: -4_000), c0 = content.view.convert(NSPoint(x: f0.midX, y: f0.midY), to: container)
        XCTAssertTrue(content.view.rect(of: scrollEl) == f0 && viewportHit(c0) === content.view)
        let passes = content.view.renderPasses
        CATransaction.begin(); CATransaction.setDisableActions(true); scroll.position.y -= 48; CATransaction.commit()
        content.view.refreshProjectedTooltips()
        let moved = f0.offsetBy(dx: 0, dy: -48), cm = content.view.convert(NSPoint(x: moved.midX, y: moved.midY), to: container)
        XCTAssertTrue(content.view.rect(of: scrollEl) == moved && content.view.renderPasses == passes && content.view.hitTest(c0) == nil && viewportHit(cm) === content.view && content.view.tooltipRegions.contains { $0.rect == moved && $0.text == "Alice" })
        let axMoved = try XCTUnwrap(content.view.accessibilityHitTest(window.convertPoint(toScreen: content.view.convert(NSPoint(x: moved.midX, y: moved.midY), to: nil))) as? NSAccessibilityProtocol)
        XCTAssertTrue(axMoved.accessibilityLabel() == "Alice" && axMoved.accessibilityRole() == .button)
        content.detach(node, updateImmediately: false); pinned.place([.init(node: node, frame: moved)]); content.place([])
        XCTAssertTrue(node.layer === layer && node.surface === pinned && viewportHit(cm) === pinned.view && content.isEmpty)
    }

    func testFadeRemovalAndReattachmentDuringFade() throws {
        UITestBootstrap.install()
        for reattach in [false, true] {
            let scene = try XCTUnwrap(ChatFloatingAvatarSurface(frame: NSRect(x: 0, y: 0, width: 100, height: 100)))
            let window = NSWindow(contentRect: scene.view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = scene.view; window.orderFrontRegardless()
            defer { window.close() }
            var recycled: [ChatFloatingAvatarNode] = []
            scene.recycle = { recycled.append($0) }
            let node = ChatFloatingAvatarNode(), rect = CGRect(origin: .zero, size: ChatFloatingAvatarNode.size)
            scene.place([.init(node: node, frame: rect)])
            scene.remove(node, animated: true)
            if reattach { scene.place([.init(node: node, frame: rect)]) }
            node.layer.removeAnimation(forKey: "opacity")
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(scene.contains(node), reattach)
            XCTAssertEqual(scene.avatars.count, reattach ? 1 : 0)
            XCTAssertEqual(recycled.count, reattach ? 0 : 1)
        }
    }
}
