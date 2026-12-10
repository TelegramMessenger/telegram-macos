import AppKit
import XCTest
import LoomCore
import LoomUI
import LoomTelegram
import InputTextView
import InputDataUI
@testable import LoomNative
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatInputChromeGlassPressTests: XCTestCase {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    final class RealGlass: LoomHostedGlass {
        let glass: LiquidGlassView
        var view: NSView { glass }
        init(_ spec: LoomGlassSpec) {
            glass = LiquidGlassView(frame: .zero, cornerRadius: spec.radius, hasShadow: spec.shadow, hasBorder: spec.border, tintAlpha: spec.tintAlpha)
        }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
            update(spec, size: size, transition: transition, layout: .standalone)
        }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
            glass.cornerRadius = spec.radius
            guard layout != .deferred else { return }
            if layout == .grouped {
                glass.updateLayout(size: size, transition: .immediate)
                return
            }
            glass.frame = CGRect(origin: .zero, size: size)
            glass.updateLayout(size: size, transition: .immediate)
        }
    }

    final class RealGroup: LoomHostedGlassGroup {
        let container: GlassContainerView
        var view: NSView { container }
        init(spacing: CGFloat) { container = GlassContainerView(frame: .zero, flipped: true, spacing: spacing) }
        func add(_ glass: LoomHostedGlass) { container.addGhost((glass as! RealGlass).glass) }
        func remove(_ glass: LoomHostedGlass) { container.removeGhost((glass as! RealGlass).glass) }
        func setOrder(_ glasses: [LoomHostedGlass]) -> Bool { container.setGhostOrder(glasses.map { ($0 as! RealGlass).glass }) }
        func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
            let member = (glass as! RealGlass).glass
            container.setGhostFrame(member, frame: frame, duration: transition?.duration ?? 0, timingFunction: transition?.timingFunction)
            let effect: NSView = member.effectView
            return [(effect.superview === member ? member : effect).layer].compactMap { $0 }
        }
        func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
            container.setGhostTransform((glass as! RealGlass).glass, transform: transform, spring: spring.map { GlassTouchEffect.SpringParameters(mass: $0.mass, stiffness: $0.stiffness, damping: $0.damping, initialVelocity: 0) })
        }
        func layout(size: CGSize) { container.updateLayout(size: size, transition: .immediate) }
    }

    func testRebuildingGroupedGlassKeepsTheComposerLayoutTarget() throws {
        UITestBootstrap.install()
        guard System.liquidGlassAvailable else { throw XCTSkip("liquid glass is not available") }
        let wasEnabled = System.liquidGlass
        System.liquidGlass = true
        defer { System.liquidGlass = wasEnabled }

        let group = GlassContainerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 60), spacing: 5)
        let ghost = LiquidGlassView(frame: .zero, customTint: .red)
        group.addGhost(ghost)
        let target = NSRect(x: 950, y: 8, width: 40, height: 40)
        group.setGhostFrame(ghost, frame: target, transition: .immediate)

        let animatedEffect: NSView = ghost.effectView
        animatedEffect.frame = target.offsetBy(dx: -400, dy: 0)
        ghost.customTint = .blue

        XCTAssertFalse(ghost.effectView === animatedEffect)
        XCTAssertTrue(ghost.effectView.superview === group.glassContent)
        XCTAssertEqual(ghost.effectView.frame, target)
        XCTAssertEqual(ghost.frame, target)
    }

    func testAttachPressThroughTheWindowLiftsAndStretchesTheNativeChromeGlass() throws {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        try XCTSkipIf(session?["CGSSessionScreenIsLocked"] as? Bool == true, "a press lifts the glass only in a visible window, and no window is visible while the login session is locked")
        UITestBootstrap.install()
        System.liquidGlass = System.liquidGlassAvailable
        defer { System.liquidGlass = false }
        var groups: [RealGroup] = []
        let size = NSSize(width: 600, height: 52)
        let root = Flipped(frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        content.wantsLayer = true
        window.contentView = content
        window.orderFront(nil)
        let environment = LoomUIEnvironment {
            var c = LoomUIContext(theme: .light, localize: { $0 })
            c.makeGlass = { RealGlass($0) }
            c.makeGlassGroup = { s in let g = RealGroup(spacing: s); groups.append(g); return g }
            return c
        }
        let chrome = try XCTUnwrap(ChatScreenChromeHost(account: nil, environment: environment, frame: content.bounds, chatTheme: theme))
        chrome.layout(size: content.bounds.size)
        content.addSubview(chrome.view)
        root.frame.origin = NSPoint(x: 0, y: 248)
        content.addSubview(root)
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        let rootGlass = try XCTUnwrap(ChatInputRootGlassLoomHost(environment: environment, size: size, chatTheme: theme))
        rootGlass.screen.attach(to: host, role: "glass")
        host.roleGlassPress = { [weak rootGlass] role, transform, motion in
            rootGlass?.press(role: role, transform: transform, motion: motion) ?? false
        }
        host.glassHost = chrome.glassView
        host.glassPress = { [weak chrome] id, transform, motion in
            chrome?.press(inputGlass: id, transform: transform, motion: motion)
        }
        host.rendersOwnGlass = false
        let slot = try XCTUnwrap(ChatInputButtonLoomSlot(environment: environment, role: "attach", frame: NSRect(x: 0, y: 0, width: 40, height: 40), image: nil, tappable: true, press: 1, label: "attach"))
        slot.screen.role = "attach"
        let glassDrag = ChatInputGlassDrag()
        glassDrag.press = { [weak rootGlass] transform, motion in rootGlass?.press(.attach, transform: transform, motion: motion) }
        slot.onDrag = { glassDrag.drag($0, $1, $2) }
        slot.screen.attach(to: host, role: "attach")
        let attach = try XCTUnwrap(slot.screen.part)
        let frames: [ChatInputRootGlassLoomHost.Slot: NSRect] = [.attach: NSRect(x: 10, y: 6, width: 40, height: 40)]
        host.setPlacements(["glass": ChatInputDocumentPlacement(frame: root.bounds), "attach": ChatInputDocumentPlacement(frame: frames[.attach]!)], order: ["glass", "attach"])
        host.sync(motion: nil)
        host.view.frame = root.bounds
        host.view.updateNow()
        rootGlass.set(.attach, frame: frames[.attach]!, hidden: false, motion: .immediate)
        rootGlass.commit()
        host.sync(motion: nil)
        host.view.updateNow()
        chrome.update(inputGlass: [ChatScreenChromeHost.InputMember(id: "glass.attach", frame: frames[.attach]!.offsetBy(dx: 0, dy: 248), radius: 20)], motion: .immediate)
        window.displayIfNeeded()
        CATransaction.flush()

        let center = NSPoint(x: 30, y: 26)
        func send(_ type: NSEvent.EventType, _ point: NSPoint) {
            let p = host.view.convert(point, to: nil)
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
        guard System.liquidGlass, let group = groups.first, let ghost = group.container.ghosts.first else { throw XCTSkip("liquid glass is not available") }
        let id = ObjectIdentifier(ghost)
        func pressed() -> [CALayer] { group.container.ghostPresses[id]?.layers ?? [] }
        func contentIdentity() -> Bool {
            ["box", "button"].map { attach.prefix + $0 }.compactMap { (host.view.element(id: $0)?.renderObject as? CALayer)?.transform }.allSatisfy(CATransform3DIsIdentity)
        }
        func icon() throws -> CATransform3D {
            try XCTUnwrap((host.view.element(id: attach.prefix + "icon")?.renderObject as? CALayer)?.transform, "the icon rides with the glass")
        }
        send(.leftMouseDown, center)
        let lifted = pressed()
        XCTAssertFalse(lifted.isEmpty, "a mouse down on attach lifts every native element layer of its chrome glass")
        let liftedX = lifted.map(\.transform.m41)
        for layer in lifted {
            XCTAssertEqual(layer.transform.m11, 1 + 4 / 40, accuracy: 0.001)
        }
        XCTAssertEqual(try icon().m11, 1 + 4 / 40, accuracy: 0.001)
        XCTAssertTrue(contentIdentity())
        send(.leftMouseDragged, NSPoint(x: center.x + 2, y: center.y))
        let stretched = pressed()
        XCTAssertEqual(stretched.count, lifted.count)
        for layer in stretched {
            XCTAssertGreaterThan(layer.transform.m11, layer.transform.m22, "the glass stretches toward the pointer")
        }
        for (layer, x) in zip(stretched, liftedX) {
            XCTAssertGreaterThan(layer.transform.m41, x, "the glass moves toward the pointer")
        }
        XCTAssertTrue(contentIdentity())
        for dx in [4, 10, 16] as [CGFloat] {
            send(.leftMouseDragged, NSPoint(x: center.x + dx, y: center.y))
            let dragged = pressed()
            XCTAssertFalse(dragged.isEmpty, "a drag past the gesture threshold keeps the press (\(dx))")
            XCTAssertNotNil(group.container.ghostPresses[id]?.transform, "\(dx)")
            for layer in dragged {
                XCTAssertGreaterThan(layer.transform.m11, layer.transform.m22, "\(dx)")
            }
            let follow = try icon()
            XCTAssertGreaterThan(follow.m11, follow.m22, "the icon stretches with the glass (\(dx))")
            XCTAssertGreaterThan(follow.m41, 0, "the icon moves toward the pointer with the glass (\(dx))")
        }
        XCTAssertTrue(contentIdentity())
        send(.leftMouseUp, center)
        XCTAssertNil(group.container.ghostPresses[id]?.transform)
        XCTAssertTrue(CATransform3DIsIdentity(try icon()))
        withExtendedLifetime((window, chrome, rootGlass)) {}
        window.close()
    }
}
