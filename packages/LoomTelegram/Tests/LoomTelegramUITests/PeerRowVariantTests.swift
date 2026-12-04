import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PeerRowVariantTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static func box(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w * 2, height: h * 2))
        return ctx.makeImage()!
    }

    private static let sizes: [String: (Int, Int)] = ["icon.chatToggleSelected": (20, 20), "icon.chatToggleUnselected": (20, 20), "icon.deleteItem": (24, 24), "icon.deleteItemDisabled": (24, 24), "icon.peerCheck": (16, 16), "icon.call": (20, 20), "icon.video": (22, 18), "icon.premiumRequiredForward": (18, 18), "icon.callOutgoing": (14, 12)]

    private func makeView(_ source: String, state: [String: Value] = [:]) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        var theme = LoomTheme.light
        var images: [String: CGImage] = [:]
        for (name, size) in PeerRowVariantTests.sizes { images[name] = PeerRowVariantTests.box(size.0, size.1) }
        theme.images = { images[$0] }
        let view = LoomView(document: try Document(data: doc.encoded()), theme: theme, initialState: state, frame: NSRect(x: 0, y: 0, width: 400, height: 600), images: FakeImageSource())
        view.structuralAnimation = 0.2
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func all(_ view: LoomView, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        view.runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func row(_ view: LoomView, _ id: String) throws -> NSRect {
        try XCTUnwrap(all(view) { $0.style.id == id }.first.map { view.rect(of: $0) })
    }

    private func image(_ view: LoomView, _ name: String) -> [NSRect] {
        all(view) { $0.kind == .image && $0.style.image == name }.map { view.rect(of: $0) }
    }

    private func text(_ view: LoomView, _ value: String) -> NSRect? {
        all(view) { $0.kind == .text && $0.style.text == value }.first.map { view.rect(of: $0) }
    }

    private func click(_ view: LoomView, _ r: NSRect) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let p = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
            let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            type == .leftMouseDown ? view.mouseDown(with: e) : view.mouseUp(with: e)
        }
    }

    func testSelectionCircleLeftAndRight() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "pl", avatar: "peer:1", title: "Left", select: "left", picked: true)
                RowSeparator(inset: 36 + 10 + 34)
                PeerRow(id: "pr", avatar: "peer:2", title: "Right", select: "right")
            }
        }
        """)
        let left = try row(view, "pl"), right = try row(view, "pr")
        let checks = image(view, "icon.chatToggleUnselected")
        XCTAssertEqual(checks.count, 2)
        XCTAssertEqual(checks[0].minX - left.minX, 14, "legacy deleteInset")
        XCTAssertEqual(checks[0].minY - left.minY, 15, "centerY in the 50 pt row")
        let avatar = try XCTUnwrap(image(view, "peer:1").first)
        XCTAssertEqual(avatar.minX - left.minX, 48, "container moves to innerInsets.left + 20 + innerInsets.right")
        XCTAssertEqual(try XCTUnwrap(text(view, "Left")).minX - left.minX, 48 + 36 + 10)
        let divider = try XCTUnwrap(all(view) { $0.kind == .divider }.first.map { view.rect(of: $0) })
        XCTAssertEqual(divider.minX - left.minX, 48 + 36 + 10, "the separator follows the moved text")
        XCTAssertEqual(checks[1].maxX, right.maxX - 14)
        XCTAssertEqual(try XCTUnwrap(image(view, "peer:2").first).minX - right.minX, 14)
        XCTAssertEqual(all(view) { $0.style.image == "icon.chatToggleUnselected" && $0.style.checkmark == "icon.chatToggleSelected" }.count, 2)
    }

    func testTapsFollowInvokeAction() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "a", avatar: "peer:1", title: "A", select: "left")
                PeerRow(id: "b", avatar: "peer:2", title: "B", select: "left", passLeft: true)
                PeerRow(id: "c", avatar: "peer:3", title: "C", select: "right")
                PeerRow(id: "d", avatar: "peer:4", title: "D", deleting: true)
                PeerRow(id: "e", avatar: "peer:5", title: "E", deleting: true, deletable: false)
                PeerRow(id: "f", avatar: "peer:6", title: "F", switchable: true, on: true)
                PeerRow(id: "g", avatar: "peer:7", title: "G", deleting: true, enabled: false)
            }
        }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(([name] + args.map { $0.text }).joined(separator: ":")) }
        for id in ["a", "b", "c", "d", "e", "f", "g"] { click(view, try row(view, id)) }
        XCTAssertEqual(events, ["open:a", "pick:b", "pick:c", "open:e", "toggle:f", "disabled:g"])
        events = []
        let deletes = image(view, "icon.deleteItem")
        XCTAssertEqual(deletes.count, 1, "deletable: false hides the button, the disabled row shows deleteItemDisabled")
        XCTAssertEqual(image(view, "icon.deleteItemDisabled").count, 1)
        let d = try row(view, "d")
        XCTAssertEqual(deletes[0].minX - d.minX, 14)
        XCTAssertEqual(deletes[0].minY - d.minY, 13)
        XCTAssertEqual(try XCTUnwrap(image(view, "peer:4").first).minX - d.minX, 52, "innerInsets.left + 24 + innerInsets.right")
        click(view, deletes[0])
        click(view, try XCTUnwrap(image(view, "icon.deleteItemDisabled").first))
        XCTAssertEqual(events, ["remove:d"], "a disabled row's delete button does nothing, as legacy")
    }

    func testTagValueActionsAndButton() throws {
        let view = try makeView("""
        state actions = [["id": "call", "icon": "icon.call", "label": "Call"], ["id": "video", "icon": "icon.video", "label": "Video"]]
        Screen {
            Card {
                PeerRow(id: "t", avatar: "peer:1", title: "Tagged", tag: "admin", tagColor: "#ff9500", tagTap: true)
                PeerRow(id: "v", avatar: "peer:2", title: "Valued", value: "owner", tagTap: true)
                PeerRow(id: "a", avatar: "peer:3", title: "Actions", actions: actions)
                PeerRow(id: "b", avatar: "peer:4", title: "Button", button: "Join")
            }
        }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(([name] + args.map { $0.text }).joined(separator: ":")) }
        let t = try row(view, "t")
        let tag = try XCTUnwrap(text(view, "admin"))
        let pill = try XCTUnwrap(all(view) { $0.kind == .button && $0.children.first?.style.text == "admin" }.first.map { view.rect(of: $0) })
        XCTAssertEqual(pill.maxX, t.maxX - 14)
        XCTAssertEqual(pill.width, tag.width + 10, "\(pill) \(tag)")
        XCTAssertEqual(pill.height, tag.height + 2, "TextViewLayout height + 2")
        let a = try row(view, "a")
        let call = try XCTUnwrap(image(view, "icon.call").first), video = try XCTUnwrap(image(view, "icon.video").first)
        XCTAssertEqual(video.maxX, a.maxX - 10)
        XCTAssertEqual(video.minX - call.maxX, 10)
        let b = try row(view, "b")
        let join = try XCTUnwrap(text(view, "Join"))
        let button = try XCTUnwrap(all(view) { $0.kind == .button && $0.children.first?.style.text == "Join" }.first.map { view.rect(of: $0) })
        XCTAssertEqual(button.maxX, b.maxX - 10)
        XCTAssertEqual(button.width, join.width + 16, "\(button) \(join)")
        XCTAssertEqual(button.height, join.height + 8, "TextViewLayout height + 8")
        click(view, tag)
        click(view, try XCTUnwrap(text(view, "owner")))
        click(view, video)
        click(view, join)
        click(view, b)
        XCTAssertEqual(events, ["tag:t", "tag:v", "action:a:video", "button:b", "open:b"])
    }

    func testEditModeSlidesAndBouncesLikeLegacy() throws {
        let view = try makeView("""
        state editing = false
        state picking = false
        Screen {
            Card {
                PeerRow(id: "d", avatar: "peer:1", title: "Delete me", deleting: editing)
                RowSeparator(inset: 36 + 10 + (picking ? 34 : 0) + (editing ? 38 : 0))
                PeerRow(id: "s", avatar: "peer:2", title: "Pick me", select: picking ? "left" : "")
            }
        }
        """)
        XCTAssertTrue(image(view, "icon.deleteItem").isEmpty)
        let avatar = try XCTUnwrap(all(view) { $0.style.image == "peer:1" }.first)
        let avatarLayer = try XCTUnwrap(avatar.renderObject as? CALayer)
        view.runtime.set("editing", .bool(true))
        view.runtime.set("picking", .bool(true))
        view.updateNow()
        let move = try XCTUnwrap(avatarLayer.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual(move.duration, 0.2, accuracy: 0.001)
        XCTAssertEqual(move.timingFunction, CAMediaTimingFunction(name: .easeOut))
        let delete = try XCTUnwrap(all(view) { $0.style.transition == "slideLeading" }.first?.renderObject as? CALayer)
        let slide = try XCTUnwrap(delete.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(slide.keyPath, "transform.translation.x")
        XCTAssertEqual(slide.fromValue as? CGFloat, -38, "from x = -24 to the 14 pt inset, as legacy")
        let check = try XCTUnwrap(all(view) { $0.style.transition == "bounce" }.first?.renderObject as? CALayer)
        let pop = try XCTUnwrap(check.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertEqual(pop.fromValue as? CGFloat, 0.1)
        XCTAssertEqual(pop.mass, 5)
        XCTAssertEqual(pop.stiffness, 900)
        XCTAssertEqual(pop.damping, 88)
        XCTAssertNotNil(check.animation(forKey: "appearOpacity"))
        let divider = try XCTUnwrap(all(view) { $0.kind == .divider }.first)
        XCTAssertEqual(view.rect(of: divider).minX - (try row(view, "d")).minX, 14 + 36 + 10 + 34 + 38)
    }

    func testFirstRenderDoesNotAnimate() throws {
        let view = try makeView("""
        Screen { Card { PeerRow(id: "d", avatar: "peer:1", title: "A", select: "left", deleting: true) } }
        """)
        for e in all(view, { !$0.style.transition.isEmpty }) {
            XCTAssertNil((e.renderObject as? CALayer)?.animation(forKey: "appear"))
        }
    }

    func testVoiceOver() throws {
        let view = try makeView("""
        Screen {
            Card {
                PeerRow(id: "a", avatar: "peer:1", title: "Alice", select: "right", picked: true)
                PeerRow(id: "b", avatar: "peer:2", title: "Bob", deleting: true)
            }
        }
        """)
        let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        let summary = elements.map { "\($0.accessibilityRole()!.rawValue)|\($0.accessibilityLabel() ?? "")|\(String(describing: $0.accessibilityValue() ?? ""))" }
        XCTAssertEqual(summary.first, "AXCheckBox|Alice|1")
        XCTAssertTrue(summary.contains { $0.hasPrefix("AXButton|Bob") }, "\(summary)")
        let bob = try XCTUnwrap(elements.first { $0.accessibilityLabel() == "Bob" })
        XCTAssertEqual(bob.accessibilityCustomActions()?.map { $0.name }, ["VoiceOver.Common.Remove"])
    }

    func testLegacyListDecorations() throws {
        let view = try makeView("""
        Screen {
            VStack(spacing: 1) {
                PeerRow(id: "lock", avatar: "peer:1", title: "Lock", status: "seen", height: 48, inset: 10, photoBadge: "icon.premiumRequiredForward")
                PeerRow(id: "paid", avatar: "peer:2", title: "Paid", status: "channel", height: 48, inset: 10, paidBadge: "peer:paid", paidWidth: 40)
                PeerRow(id: "plain", avatar: "peer:3", title: "Plain", status: "channel", height: 48, inset: 10)
                PeerRow(id: "mono", avatar: "peer:4", title: "Mono", status: "channel", height: 48, inset: 10, monoforum: true)
                PeerRow(id: "call", avatar: "peer:5", title: "Call", status: "outgoing", height: 46, inset: 10, statusImage: "icon.callOutgoing")
            }
        }
        """)
        let avatars = all(view) { $0.kind == .image && $0.style.image.hasPrefix("peer:") && $0.style.image != "peer:paid" }.map { view.rect(of: $0) }
        XCTAssertEqual(avatars.count, 5)
        let lockRow = try row(view, "lock")
        XCTAssertEqual(avatars[0].minX - lockRow.minX, 10, "legacy list inset")
        let lock = try XCTUnwrap(image(view, "icon.premiumRequiredForward").first)
        XCTAssertEqual(lock.midX - avatars[0].minX, 31, "legacy: bounds.maxX - w / 2 + 5")
        XCTAssertEqual(lock.minY - avatars[0].minY, 17, "legacy: bounds.midY + 5 in a 48 pt row")
        let paidTitle = try XCTUnwrap(text(view, "Paid"))
        let paid = try XCTUnwrap(image(view, "peer:paid").first)
        XCTAssertEqual(paid.minX - paidTitle.maxX, 4)
        XCTAssertEqual(paid.minY, paidTitle.minY)
        XCTAssertEqual(paid.size, NSSize(width: 40, height: 18))
        let paidStatus = try XCTUnwrap(text(view, "channel"))
        let rows = try ["paid", "plain"].map { try row(view, $0) }
        let statuses = all(view) { $0.kind == .text && $0.style.text == "channel" }.map { view.rect(of: $0) }
        XCTAssertEqual(statuses[0].minY - rows[0].minY, statuses[1].minY - rows[1].minY, "the badge doesn't push the status down")
        XCTAssertEqual(paidStatus.minX, paidTitle.minX)
        let monoTitle = try XCTUnwrap(text(view, "Mono"))
        let pill = try XCTUnwrap(text(view, "ChatList.Monoforum.Holder"))
        XCTAssertEqual(pill.minX - monoTitle.maxX, 2 + 2)
        let callTitle = try XCTUnwrap(text(view, "Call"))
        let icon = try XCTUnwrap(image(view, "icon.callOutgoing").first)
        let outgoing = try XCTUnwrap(text(view, "outgoing"))
        XCTAssertEqual(icon.minX, callTitle.minX)
        XCTAssertEqual(outgoing.minX - icon.maxX, 4)
        XCTAssertEqual(icon.minY - outgoing.minY, 2)
    }
}
