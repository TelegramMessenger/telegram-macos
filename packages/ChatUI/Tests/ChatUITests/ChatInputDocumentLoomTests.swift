import AppKit
import InputDataUI
import InputTextView
import XCTest
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import PlatformLoom; import FoundationUtils; import Colors
@testable import PlatformMac
@testable import ChatUI
@testable import ChatInputPanel

extension Value { static func slot(_ frame: NSRect, _ style: LoomRecord = [:]) -> Value { .record(style.merging(["frame": ChatInputRootPlanner.rectValue(frame)])) } }
extension ChatInputDocumentHost {
    func place(_ next: [String: Value], transition: ContainedViewLayoutTransition? = nil) { planningRuntime.set("placements", .record(LoomRecord(next))); planningRuntime.set("entrance", true); place(transition: transition) }
}
final class ChatInputDocumentLoomTests: XCTestCase {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }
    private func makeEnv() -> LoomUIEnvironment { LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } }
    private func makeHost(frame: NSRect, textView: InputEditingSession = InputEditingSession(size: .zero), in parent: NSView? = nil) throws -> ChatInputDocumentHost {
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: makeEnv(), frame: frame, textView: textView))
        parent?.addSubview(host.view); return host
    }
    private func makeWindow(_ size: NSSize, flipped: Bool = true, styleMask: NSWindow.StyleMask = [.borderless]) -> (NSWindow, NSView) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let c: NSView = flipped ? Flipped(frame: NSRect(origin: .zero, size: size)) : NSView(frame: NSRect(origin: .zero, size: size))
        c.wantsLayer = true; w.contentView = c; return (w, c)
    }
    private func sendMouse(_ type: NSEvent.EventType, to view: NSView, location: NSPoint, window: NSWindow) throws {
        let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { view.mouseDown(with: e) } else if type == .leftMouseDragged { view.mouseDragged(with: e) } else { view.mouseUp(with: e) }
    }
    private static func flip(_ rect: NSRect, height: CGFloat) -> NSRect { NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height) }
    private static func drawnOrigin(_ layer: CALayer, upTo top: CALayer, start: Bool) -> CGPoint? {
        var origin = layer.convert(layer.bounds, to: top).origin, current: CALayer? = layer
        while let l = current, l !== top {
            guard let parent = l.superlayer else { return nil }
            if start {
                for key in l.animationKeys() ?? [] {
                    guard let anim = l.animation(forKey: key) as? CABasicAnimation, anim.keyPath == "position", let from = (anim.fromValue as? NSValue)?.pointValue else { continue }
                    let moved = anim.isAdditive ? CGPoint(x: l.position.x + from.x, y: l.position.y + from.y) : from
                    let m = parent.convert(l.position, to: top), d = parent.convert(moved, to: top)
                    origin.x += d.x - m.x; origin.y += d.y - m.y
                }
            }
            current = parent
        }
        return origin
    }

    func testPartLifecycleButtonsGlassAndOverlayRetirement() throws {
        UITestBootstrap.install()
        let env = makeEnv(), f = CGRect(x: 24, y: 12, width: 40, height: 40)
        let slot = try XCTUnwrap(ChatInputPartScreen(.bundled(id: "chat.input.iconbutton", bundle: ChatInputPanelBundle.bundle), environment: env, frame: .zero))
        let state: Value = .record(["role": .string("attach"), "label": .string("Attach"), "tap": .bool(true)])
        XCTAssertTrue(slot.handle("update", [state]))
        slot.updateStandaloneFrame(f); XCTAssertNil(slot.standaloneView)
        let root = Flipped(frame: CGRect(x: 0, y: 0, width: 400, height: 200)), standalone = try XCTUnwrap(slot.view as? LoomView)
        root.addSubview(standalone)
        XCTAssertTrue(root.subviews == [standalone] && standalone.frame == f && standalone.runtime.value(of: "s") == state)
        let doc = try makeHost(frame: root.bounds, in: root)
        slot.attach(to: doc, role: "attach", frame: f)
        XCTAssertTrue(standalone.superview == nil && slot.standaloneView == nil && slot.view === doc.view && slot.value(of: "s") == state)
        let repl = f.offsetBy(dx: 7, dy: 3), docFrame = doc.view.frame
        slot.updateStandaloneFrame(repl)
        XCTAssertTrue(doc.view.frame == docFrame && !doc.view.isHidden && slot.standaloneView == nil)
        slot.detach()
        XCTAssertTrue(slot.standaloneView == nil && slot.view.frame == repl && slot.value(of: "s") == state)

        var resources = ["chat.input": try XCTUnwrap(ChatInputDocumentKinds.document("chat.input"))]
        XCTAssertFalse(ChatInputDocumentKinds.hasRequiredDocuments { resources[$0] })
        resources[ChatInputDocumentKinds.recordingPanelID] = try XCTUnwrap(ChatInputDocumentKinds.document(ChatInputDocumentKinds.recordingPanelID))
        XCTAssertTrue(ChatInputDocumentKinds.hasRequiredDocuments { resources[$0] })

        let frame = NSRect(x: 0, y: 0, width: 320, height: 64), fRoot = Flipped(frame: frame), host = try makeHost(frame: frame, in: fRoot)
        let buttons = ChatInputPartScreen(kind: "fieldbuttons", state: [:], images: nil)
        buttons.attach(to: host, role: "fieldbuttons")
        host.place(["fieldbuttons": .slot(frame), "selection": .slot(frame)])
        func layout(_ slots: Value, width: CGFloat, animated: Bool = false) {
            host.planningRuntime.set("fieldSlots", slots)
            host.drive("fieldButtonsLayout", [loomD(width), 64, [:], ["duration": 0], .bool(animated), .double(CACurrentMediaTime())])
        }
        func btnState() throws -> LoomRecord { if case let .record(s)? = host.planningRuntime.value(of: "fieldButtons") { return s } else { return try XCTUnwrap(nil as LoomRecord?) } }
        layout(["scheduled": ["shown": true]], width: frame.width)
        host.sync(motion: nil)
        host.batch {
            layout(["keyboard": ["shown": true]], width: frame.width, animated: true)
            layout(["keyboard": ["shown": true]], width: 280)
            host.sync(motion: nil)
        }
        let animated = try btnState(), records = try XCTUnwrap(animated["buttons"]?.asList), leaving = try XCTUnwrap(host.view.element(id: buttons.prefix + "tap.scheduled"))
        guard case let .record(dep)? = records.last else { return XCTFail() }
        XCTAssertTrue(animated["anim"] == .bool(true) && animated["w"] == .double(280) && records.count == 3 && dep["id"] == .string("scheduled") && dep["state"] == .string("gone"))
        XCTAssertTrue(leaving.style.onTap == nil && host.view.element(id: buttons.prefix + "tap.keyboard")?.style.onTap != nil)

        let chipId = "k1.glass.chip.example"
        let chipRoot = Flipped(frame: frame), chipHost = try makeHost(frame: frame, in: chipRoot)
        chipHost.place(overlays: ["chips": ChatInputRootPlanner.rectValue(frame)])
        chipHost.extraSlots = { ["chips": ["prefix": "k1.", "fade": .double(ChatActionChipsLoom.fadeDuration), "slots": [["id": "glass.chip.example", "frame": ChatInputRootPlanner.rectValue(NSRect(x: 12, y: 4, width: 60, height: 24)), "radius": 12]]]] }
        chipHost.sync(motion: nil)
        XCTAssertTrue(try XCTUnwrap(chipHost.view.element(id: chipId)).style.transition == "|fade/0.2" && chipHost.view.interactiveElement(at: NSPoint(x: 25, y: 12)) == nil)
        chipHost.extraSlots = nil; chipHost.sync(motion: nil)
        XCTAssertTrue(chipHost.view.element(id: chipId) == nil && chipHost.view.element(id: "glass.group") != nil)

        let selRoot = Flipped(frame: frame), selHost = try makeHost(frame: frame, in: selRoot)
        selHost.place(["selection": .slot(frame)])
        var taps: [String] = []
        func makeSel(_ name: String, x: CGFloat) -> ChatInputPartScreen {
            let b = LoomRecord(["w": .int(40), "h": .int(40), "x": .int(0), "y": .int(0), "alpha": .int(1), "enabled": .bool(true), "label": .string(name)])
            let p = ChatInputPartScreen(kind: "selection", state: ["s": .record(LoomRecord(["w": .int(40), "h": .int(40), "delete": .record(b)]))], images: nil)
            p.onEvent = { e, args in XCTAssertTrue(e == "partTap" && args.last?.asString == "delete"); taps.append(name) }
            p.role = "selection"; p.roleFrame = NSRect(x: x, y: 0, width: 40, height: 40); return p
        }
        func tap(_ x: CGFloat, _ part: ChatInputPartScreen) throws {
            let el = try XCTUnwrap(selHost.view.interactiveElement(at: NSPoint(x: x, y: 20)))
            XCTAssertEqual(el.style.id, part.prefix + "delete")
            selHost.view.runtime.perform(action: try XCTUnwrap(el.style.onTap), on: el)
        }
        func retireDurations(_ l: CALayer) -> [Double] { (l.animation(forKey: "retire").map { [$0.duration] } ?? []) + (l.sublayers ?? []).flatMap(retireDurations) }
        let s1 = makeSel("first", x: 0), s2 = makeSel("second", x: 80), s3 = makeSel("third", x: 160)
        selHost.attach(s1, animated: false); selHost.sync(motion: nil); try tap(20, s1)
        var renders = 0; let onUpdate = selHost.view.onUpdate; selHost.view.onUpdate = { onUpdate?($0); renders += 1 }
        selHost.detach(s1, fade: 0.2); selHost.attach(s2, animated: true); selHost.sync(motion: nil)
        XCTAssertTrue(renders == 2 && selHost.view.interactiveElement(at: NSPoint(x: 20, y: 20)) == nil && selHost.view.runtime.value(of: "parts")?.asList?.count == 1 && selHost.row(s2) != nil)
        try tap(100, s2)
        selHost.detach(s2, fade: 0.18); selHost.attach(s3, animated: true); selHost.sync(motion: nil)
        XCTAssertTrue(try selHost.view.interactiveElement(at: NSPoint(x: 100, y: 20)) == nil && selHost.view.runtime.value(of: "parts")?.asList?.count == 1 && selHost.row(s3) != nil && retireDurations(XCTUnwrap(selHost.view.layer)).sorted() == [0.18, 0.2])
        try tap(180, s3); XCTAssertEqual(taps, ["first", "second", "third"])
    }

    func testAttachMorphRegionFollowsTheButtonThroughMovesPressAndRemoval() throws {
        UITestBootstrap.install()
        let (window, content) = makeWindow(NSSize(width: 600, height: 300), styleMask: [.titled]); defer { window.close() }
        let root = Flipped(frame: NSRect(x: 0, y: 248, width: 600, height: 52)); content.addSubview(root)
        let host = try makeHost(frame: root.frame, in: content)
        let slot = try XCTUnwrap(ChatInputPartScreen.iconButton(environment: makeEnv(), role: "attach", frame: NSRect(x: 0, y: 0, width: 40, height: 40)))
        slot.attach(to: host, role: "attach")
        func place(_ f: NSRect) { host.place(["attach": .slot(f)]); host.sync(motion: nil); host.view.updateNow(); XCTAssertEqual(host.view.convert(host.composerCanvasBounds, to: content), root.frame) }
        var holds: [Bool] = []; let resolve = { slot.buttonMorphRegion(circular: true, onHold: { holds.append($0) }) }
        for f in [NSRect(x: 10, y: 6, width: 40, height: 40), NSRect(x: 24, y: 2, width: 40, height: 40)] {
            place(f); let count = host.view.subviews.count, r = try XCTUnwrap(resolve())
            XCTAssertTrue(r.view === host.view && r.cornerRadius == 20 && host.view.subviews.count == count && r.view.convert(r.rect, to: nil) == root.convert(f, to: nil))
        }
        let f = NSRect(x: 40, y: 6, width: 40, height: 40); place(f)
        let center = root.convert(NSPoint(x: f.midX, y: f.midY), to: nil)
        try sendMouse(.leftMouseDown, to: host.view, location: center, window: window)
        let pressed = try XCTUnwrap(resolve())
        XCTAssertEqual(pressed.view.convert(pressed.rect, to: nil), root.convert(f, to: nil))
        try sendMouse(.leftMouseUp, to: host.view, location: center, window: window)
        pressed.onHold?(true); pressed.onHold?(false); XCTAssertEqual(holds, [true, false])
        slot.detach(); XCTAssertNil(resolve())
    }

    func testPressingComposerButtonsPressesTheirOwnGlass() throws {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        try XCTSkipIf(session?["CGSSessionScreenIsLocked"] as? Bool == true, "login session is locked")
        UITestBootstrap.install()
        let (window, content) = makeWindow(NSSize(width: 600, height: 300), styleMask: [.titled]); defer { window.close() }
        let root = Flipped(frame: NSRect(x: 0, y: 248, width: 600, height: 52)); content.addSubview(root)
        let host = try makeHost(frame: root.frame, in: content), rootGlass = ChatInputRootGlassLoomHost(chatTheme: theme); rootGlass.attach(to: host)
        func iconButton(_ role: String) -> ChatInputPartScreen {
            let p = ChatInputPartScreen(kind: "iconbutton", state: ["s": .record(LoomRecord(["icon": .string(role), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1), "role": .string(role)]))], images: nil)
            p.role = role; host.attach(p, animated: false); return p
        }
        let attach = iconButton("attach"), sendButton = iconButton("send")
        let frames: [ChatInputRootGlassLoomHost.Slot: NSRect] = [.attach: NSRect(x: 10, y: 6, width: 40, height: 40), .voice: NSRect(x: 550, y: 6, width: 40, height: 40)]
        host.place(["glass": .slot(root.bounds), "attach": .slot(frames[.attach]!), "send": .slot(frames[.voice]!)])
        host.sync(motion: nil); host.view.updateNow()
        rootGlass.apply("layout", ["root": ["attachGlass": ChatInputRootPlanner.rectValue(frames[.attach]!), "voiceGlass": ChatInputRootPlanner.rectValue(frames[.voice]!)], "motion": ChatInputDocumentMotion.immediate.record])
        host.sync(motion: nil); host.view.updateNow()
        func glass(_ slot: ChatInputRootGlassLoomHost.Slot) throws -> CATransform3D {
            var found: Element?; host.view.runtime.root.forEachDescendant { if found == nil, $0.style.id == slot.id, $0.style.backdrop != .null { found = $0 } }
            return try XCTUnwrap(found?.renderObject as? CALayer).transform
        }
        for (part, slot) in [(attach, ChatInputRootGlassLoomHost.Slot.attach), (sendButton, .voice)] {
            let f = frames[slot]!, center = NSPoint(x: f.midX, y: f.midY)
            let p: (NSPoint) -> NSPoint = { host.view.convert(NSPoint(x: $0.x, y: $0.y + host.overhang), to: nil) }
            XCTAssertTrue(CATransform3DIsIdentity(try glass(slot)))
            try sendMouse(.leftMouseDown, to: host.view, location: p(center), window: window)
            XCTAssertEqual(try glass(slot).m11, 1 + 4 / 40, accuracy: 0.001)
            try sendMouse(.leftMouseDragged, to: host.view, location: p(NSPoint(x: center.x + 1, y: center.y)), window: window)
            XCTAssertGreaterThan(try glass(slot).m41, 0)
            XCTAssertTrue([part.prefix + "box", part.prefix + "button"].compactMap { (host.view.element(id: $0)?.renderObject as? CALayer)?.transform }.allSatisfy(CATransform3DIsIdentity))
            try sendMouse(.leftMouseUp, to: host.view, location: p(center), window: window)
            XCTAssertTrue(CATransform3DIsIdentity(try glass(slot)))
        }
        withExtendedLifetime(rootGlass) {}
    }

    func testRebuildingGroupedGlassKeepsTheComposerLayoutTarget() throws {
        UITestBootstrap.install()
        guard System.liquidGlassAvailable else { throw XCTSkip("liquid glass is not available") }
        let wasEnabled = System.liquidGlass; System.liquidGlass = true; defer { System.liquidGlass = wasEnabled }
        let group = Platform.current.glass.group(frame: NSRect(x: 0, y: 0, width: 1000, height: 60), spacing: 5)
        let ghost = Platform.current.glass.surface(palette: presentation.colors, frame: .zero, customTint: .red)
        group.addGhost(ghost)
        let target = NSRect(x: 950, y: 8, width: 40, height: 40)
        group.setGhostFrame(ghost, frame: target, transition: .immediate)
        let animatedEffect: NSView = ghost.effectView; animatedEffect.frame = target.offsetBy(dx: -400, dy: 0)
        ghost.customTint = .blue
        XCTAssertTrue(ghost.effectView !== animatedEffect && ghost.effectView.superview === group.glassContent && ghost.effectView.frame == target && ghost.frame == target)
    }

    func testGlassCurvesTintDragBubblePlacementsAndStaleMoves() throws {
        UITestBootstrap.install()
        let drag = ChatInputGlassDrag(); var calls: [(Bool, LoomGlassPressMotion)] = []
        drag.press = { calls.append(($0 != nil, $1)) }
        drag.drag(4, 2, false); drag.drag(8, 3, false); drag.drag(8, 3, true)
        XCTAssertTrue(calls.map(\.1) == [.liftOn, .immediate, .immediate, .liftOff] && calls.map(\.0) == [true, true, true, false])

        typealias Motion = ChatInputRootGlassLoomHost.Motion
        XCTAssertFalse(Motion(.immediate).isAnimated)
        let curves: [(ContainedViewLayoutTransition, String)] = [(.animated(duration: 0.2, curve: .easeOut), "easeOut"), (.animated(duration: 0.3, curve: .easeInEaseOut), "easeInOut"), (.animated(duration: 0.3, curve: .linear), "linear"), (.animated(duration: 0.4, curve: .spring), "cubic-bezier(0.5, 1.133333, 1, 1)")]
        for (t, c) in curves { XCTAssertEqual(Motion(t).curve, c) }
        XCTAssertEqual(Motion.fieldSpring, Motion(duration: 0.5, curve: "cubic-bezier(0.35, 1.35, 0.5, 1)"))
        guard case let .list(comps) = ChatInputRootGlassLoomHost.tintValue(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.4)) else { return XCTFail() }
        for (a, e) in zip(comps.compactMap(\.asDouble), [0.2, 0.4, 0.6, 0.4]) { XCTAssertEqual(a, e, accuracy: 0.0001) }

        let bFrame = ChatInputRootPlanner.shared.resolve("dictationBubble", [.null, "start", 100, 0], document: nil)
        guard case let .record(art)? = bFrame["art"], let d = art["d"]?.asString else { return XCTFail() }
        XCTAssertTrue(d.hasPrefix("M0 0 L0 0") && d.hasSuffix("M56 48"))
        XCTAssertEqual(try XCTUnwrap(ChatScreenLoomLayout()).accessory(field: NSMakeRect(60, 100, 300, 40), height: 34, chips: true), NSMakeRect(60, 60, 300, 34))

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52)); container.wantsLayer = true
        let host = try makeHost(frame: container.bounds, in: container), f = NSRect(x: 62, y: 0, width: 476, height: 40), motion = ChatInputDocumentMotion(duration: 0.2, curve: "easeOut")
        func fade() throws -> LoomRecord { guard case let .record(r)? = host.fieldView.runtime.value(of: "fade") else { throw CocoaError(.coderInvalidValue) }; return r }
        host.place(["field": .slot(f)], transition: .immediate); XCTAssertTrue(try fade()["o"] == .double(1) && fade()["d"] == .double(0))
        host.place(["field": .slot(f, ["opacity": 0, "fade": motion.record, "from": 1])], transition: .immediate)
        XCTAssertTrue(try fade()["o"] == .double(0) && fade()["from"] == .double(1) && fade()["d"] == .double(0.2) && fade()["c"] == .string("easeOut") && (host.fieldView.layer?.opacity ?? 1) == 1)
        let started = try fade()["k"]
        host.place(["field": .slot(f.offsetBy(dx: 0, dy: 1), ["opacity": 0, "fade": motion.record, "from": 1])], transition: .immediate); XCTAssertEqual(try fade()["k"], started)
        host.place(["field": .slot(f, ["opacity": 1, "fade": motion.record])], transition: .immediate); XCTAssertTrue(try fade()["o"] == .double(1) && fade()["from"] == .null && fade()["k"] != started)
        host.place(["field": .slot(f)], transition: .immediate); XCTAssertEqual(try fade()["d"], .double(0))

        let layer = CALayer(); layer.frame = NSRect(x: 62, y: 0, width: 526, height: 458); layer.anchorPoint = .zero; layer.position = NSPoint(x: 62, y: 0)
        let stale = CABasicAnimation(keyPath: "position"); stale.fromValue = NSValue(point: NSPoint(x: 62, y: 0)); stale.toValue = NSValue(point: NSPoint(x: 62, y: -418))
        let live = CABasicAnimation(keyPath: "bounds.size.height"); live.fromValue = NSNumber(value: 40); live.toValue = NSNumber(value: 458)
        let add = CABasicAnimation(keyPath: "position"); add.isAdditive = true; add.fromValue = NSValue(point: NSPoint(x: 0, y: -418)); add.toValue = NSValue(point: .zero)
        layer.add(stale, forKey: "position"); layer.add(live, forKey: "bounds.size.height"); layer.add(add, forKey: "growth")
        layer.dropStaleMoves()
        XCTAssertTrue(layer.animation(forKey: "position") == nil && layer.animation(forKey: "bounds.size.height") != nil && layer.animation(forKey: "growth") != nil)
    }

    func testAnimatedAccessoryEntryKeepsAttachAlignedAndPublishesTheDismissTarget() throws {
        UITestBootstrap.install()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52)), host = try makeHost(frame: root.bounds, in: root)
        var dismissals = 0
        let initial: Value = .record(LoomRecord(["content": .string(""), "dismiss": .string(""), "thumb": .string(""), "progress": .string("")]))
        let acc = ChatInputPartScreen(kind: "accessory", state: ["acc": initial], images: nil); acc.onEvent = { event, _ in if event == "partDismiss" { dismissals += 1 } }; acc.role = "accessory"
        let attach = ChatInputPartScreen(kind: "iconbutton", state: ["s": .record(LoomRecord(["icon": .string("attach"), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1)]))], images: nil); attach.role = "attach"
        host.attach(acc, animated: false); host.attach(attach, animated: false)
        func place(shown: Bool, transition: ContainedViewLayoutTransition) {
            let h: CGFloat = shown ? 86 : 40; root.setFrameSize(NSSize(width: 600, height: h + 12)); host.placeComposer(frame: root.bounds, transition: .immediate)
            host.planningRuntime.handle("compose", [["w": 600, "h": loomD(h + 12), "attach": 40, "send": 40, "actions": 80, "inField": true, "kind": "normal", "draft": 0, "minimum": 40, "maximum": 160, "measured": 40, "accessoryH": 36, "accessoryShown": .bool(shown)], ChatInputDocumentMotion(transition).record, .null])
            host.place(transition: transition)
        }
        let spans: (String) -> Value = { .list([.record(LoomRecord(["text": .string($0), "size": .int(13)]))]) }
        let motion: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeOut)
        place(shown: false, transition: .immediate)
        for (title, preview, hasTap) in [("Edit Message", "Original text", false), ("Reply to Alice", "An earlier message", true), ("Forward Message", "Text to forward", false)] {
            var firstY: CGFloat?
            acc.onRender = { [weak acc, weak host] in if firstY == nil, let a = acc, let h = host, let p = h.view.element(id: a.prefix + "panel") { firstY = h.view.absoluteFrame(p).minY } }
            let rec: Value = .record(LoomRecord(["width": 518, "height": 36, "canDismiss": true, "hasTap": .bool(hasTap), "thumb": .string(""), "progress": .string(""),
                                                 "content": .record(LoomRecord(["line": "line", "left": 8, "media": 0, "cutout": 0, "lineY": 0, "lineH": 36, "width": 420, "scale": 2, "header": spans(title), "headerH": 17, "headerW": 160, "title": .string(title), "message": spans(preview), "messageH": 17, "messageW": 160, "text": .string(preview), "poll": "", "pollH": 0, "quote": "", "quoteW": 0]))]))
            host.batch { XCTAssertTrue(acc.handle("update", [rec])); place(shown: true, transition: motion); place(shown: true, transition: motion) }
            let attachFrame = try XCTUnwrap(host.placement("attach")?.inputFrame("frame")), accFrame = try XCTUnwrap(host.placement("accessory")?.inputFrame("frame")), accBox = try XCTUnwrap(host.view.element(id: acc.prefix + "box"))
            let panel = try XCTUnwrap(host.view.element(id: acc.prefix + "panel"))
            XCTAssertTrue(try host.view.absoluteFrame(XCTUnwrap(host.view.element(id: attach.prefix + "box"))) == attachFrame && attachFrame.maxY == root.bounds.height - 12 && host.view.absoluteFrame(accBox) == accFrame && firstY == accFrame.minY)
            XCTAssertTrue(panel.style.accessibilityLabel == title + ". " + preview && panel.style.tapOnPress == !hasTap && panel.style.onLongPress != nil)
            var texts: [Value] = [], lineEl: Element?
            accBox.forEachDescendant { if $0.kind == .image && $0.style.image == "line" { lineEl = $0 }; if $0.kind == .text { texts.append($0.style.spans) } }
            XCTAssertTrue(try host.view.absoluteFrame(XCTUnwrap(lineEl)) == NSRect(x: accFrame.minX + 10, y: accFrame.minY, width: 2, height: 36) && texts == [spans(title), spans(preview)])
            let dismiss = try XCTUnwrap(host.view.element(id: acc.prefix + "dismiss"))
            XCTAssertEqual(host.view.absoluteFrame(dismiss).maxX, accFrame.maxX - 6); XCTAssertEqual(host.view.absoluteFrame(dismiss).midY, accFrame.midY, accuracy: 0.5)
            host.view.runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
            XCTAssertTrue(dismiss.style.accessibilityRole == "button" && dismiss.style.accessibilityLabel == "VoiceOver.DiscardPreparedContent"); acc.onRender = nil; place(shown: false, transition: motion)
            XCTAssertTrue(host.view.element(id: acc.prefix + "dismiss") == nil && host.view.element(id: acc.prefix + "panel") == nil && host.planningRuntime.value(of: "accessoryFold") == "folding")
        }
        XCTAssertEqual(dismissals, 3)
    }

    func testComposerCanvasStabilityAndWindowGrowthGuards() throws {
        UITestBootstrap.install()
        do {
            let size = NSSize(width: 600, height: 600), (window, content) = makeWindow(size); defer { window.close() }
            let chat = Flipped(frame: content.bounds), input = NSView(frame: NSRect(x: 0, y: size.height - 52, width: size.width, height: 52)); input.wantsLayer = true
            content.addSubview(chat); chat.addSubview(input)
            let doc = try makeHost(frame: input.bounds, in: input), placements = ["field": Value.slot(NSRect(x: 62, y: 0, width: 476, height: 40))]
            doc.place(placements, transition: .immediate); let initialCanvas = doc.view.frame, initialField = doc.fieldView.frame
            XCTAssertEqual(initialCanvas.height, size.height)
            for h: CGFloat in [52, 0] {
                chat.frame = NSRect(x: 0, y: h, width: size.width, height: size.height - h); input.frame.origin.y = chat.bounds.height - 52
                doc.place(placements, transition: .animated(duration: 0.2, curve: .easeOut))
                XCTAssertTrue(try doc.view.frame == initialCanvas && doc.fieldView.frame == initialField && !(XCTUnwrap(doc.view.layer).animationKeys()?.contains { $0.hasPrefix("growth") } ?? false))
            }
            window.setContentSize(NSSize(width: size.width, height: 480)); doc.place(placements, transition: .immediate)
            XCTAssertTrue(doc.view.frame.height == 480 && doc.fieldView.frame.minY == initialField.minY - 120)
        }
        do {
            let (window, content) = makeWindow(NSSize(width: 600, height: 1000)); defer { window.close() }
            let panel = Flipped(frame: NSRect(x: 0, y: 300, width: 600, height: 600)); panel.wantsLayer = true
            let inputH: CGFloat = 92, input = NSView(frame: NSRect(x: 0, y: 600 - inputH, width: 600, height: inputH)); input.wantsLayer = true; panel.addSubview(input)
            let doc = try makeHost(frame: input.bounds, in: input), rootGlass = ChatInputRootGlassLoomHost(chatTheme: theme); rootGlass.attach(to: doc)
            let send = ChatInputPartScreen(kind: "iconbutton", state: ["s": .record(LoomRecord(["icon": .string("send"), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1), "role": .string("send")]))], images: nil); send.role = "send"; doc.attach(send, animated: false)
            let spring = ChatInputRootGlassLoomHost.Motion.fieldSpring, card = NSRect(x: 12, y: 12, width: 576, height: 80)
            func layout(_ t: ContainedViewLayoutTransition) {
                rootGlass.apply("layout", ["root": ["textGlass": ChatInputRootPlanner.rectValue(card)], "motion": spring.record])
                let sp = Value.slot(Self.flip(NSRect(x: 544, y: 16, width: 40, height: 32), height: inputH), ["motion": spring.record])
                let cr = Self.flip(card, height: inputH)
                doc.place(["glass": .slot(NSRect(x: 0, y: 0, width: 0, height: inputH)), "field": .slot(cr, ["clip": ChatInputRootPlanner.rectValue(cr), "radius": 20]), "send": sp], transition: t)
                doc.view.updateNow()
            }
            func layers() throws -> [CALayer] {
                var glass: CALayer?; doc.view.runtime.root.forEachDescendant { if glass == nil, $0.style.id == "glass.text", $0.style.backdrop != .null { glass = $0.renderObject as? CALayer } }
                return [try XCTUnwrap(glass), try XCTUnwrap(doc.view.element(id: send.prefix + "box")?.renderObject as? CALayer), try XCTUnwrap(doc.fieldView.layer)]
            }
            layout(.immediate); content.addSubview(panel); CATransaction.flush()
            let top = try XCTUnwrap(panel.layer), before = try layers().map { try XCTUnwrap(Self.drawnOrigin($0, upTo: top, start: false)) }
            layout(.animated(duration: 0.22, curve: .easeOut))
            XCTAssertEqual(doc.view.frame.height, content.bounds.height)
            for (i, layer) in try layers().enumerated() {
                XCTAssertEqual(try XCTUnwrap(Self.drawnOrigin(layer, upTo: top, start: true)).y, before[i].y, accuracy: 0.5)
                XCTAssertEqual(try XCTUnwrap(Self.drawnOrigin(layer, upTo: top, start: false)).y, before[i].y, accuracy: 0.5)
                XCTAssertEqual((layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CABasicAnimation)?.keyPath?.hasPrefix("position") == true }, [])
            }
            XCTAssertEqual((doc.view.layer?.animationKeys() ?? []).filter { $0.hasPrefix("growth") }, [])
            withExtendedLifetime(rootGlass) {}
        }
        do {
            let (window, content) = makeWindow(NSSize(width: 600, height: 600), flipped: false); defer { window.close() }
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52)); root.wantsLayer = true; content.addSubview(root)
            let host = try makeHost(frame: root.bounds, in: root), field: (NSRect) -> [String: Value] = { ["field": .slot($0, ["radius": 20])] }
            host.place(field(NSRect(x: 62, y: 0, width: 476, height: 40)), transition: .immediate); CATransaction.flush()
            XCTAssertNotNil(host.fieldView.layer?.presentation())
            let grown = NSRect(x: 62, y: 0, width: 526, height: 458)
            host.place(field(grown.offsetBy(dx: 0, dy: -418)), transition: .animated(duration: ChatInputSendModel.fieldMotionDuration, curve: .easeOut))
            root.frame.size.height = 470; host.placeComposer(frame: root.bounds, transition: .immediate)
            host.place(field(grown), transition: .animated(duration: 0.2, curve: .easeOut))
            let layer = try XCTUnwrap(host.fieldView.layer)
            XCTAssertTrue(host.overhang == content.bounds.height - root.frame.height && host.fieldView.frame == grown.offsetBy(dx: 0, dy: host.overhang) && !(host.view.layer?.animationKeys()?.contains { $0.hasPrefix("growth") } == true))
            for key in layer.animationKeys() ?? [] {
                let a = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation)
                if a.keyPath == "position" { XCTAssertEqual((a.toValue as? NSValue)?.pointValue, layer.position) }
                if a.keyPath == "bounds" { XCTAssertEqual((a.toValue as? NSValue)?.rectValue.size, layer.bounds.size) }
                if a.keyPath == "bounds.size.height" { XCTAssertEqual((a.toValue as? NSNumber).map { CGFloat($0.doubleValue) }, layer.bounds.height) }
            }
        }
    }

    func testDirectEditorMountHitRegionsMarkedTextAndFocusRestore() throws {
        UITestBootstrap.install()
        do {
            let root = Flipped(frame: NSRect(x: 0, y: 0, width: 400, height: 88)), editor = InputEditingSession(size: .zero), host = try makeHost(frame: root.bounds, textView: editor, in: root)
            let field = NSRect(x: 24, y: 10, width: 300, height: 68), scroll = NSRect(x: 12, y: 24, width: 250, height: 31)
            host.place(["field": .slot(field, ["radius": 20])], transition: .immediate); host.updateTextEditor(frame: scroll, textHeight: 18, transition: .immediate)
            XCTAssertTrue(host.fieldView.superview === host.view && editor.scrollView.superview === host.fieldView && host.fieldView.isFlipped && host.view.textInputResponder(id: "chat.input.text") === editor.responder)
            XCTAssertTrue(host.fieldView.frame == field.offsetBy(dx: 0, dy: host.overhang) && editor.scrollView.frame == scroll && host.fieldView.layer?.cornerRadius == 20 && host.fieldView.layer?.masksToBounds == true)
            let sibling = NSView(frame: NSRect(x: 0, y: 0, width: 15, height: 15)); host.fieldView.addSubview(sibling)
            XCTAssertTrue(host.fieldView.hitTest(host.fieldView.convert(CGPoint(x: 5, y: 5), to: host.view)) === sibling && host.fieldView.hitTest(host.fieldView.convert(CGPoint(x: 2, y: 20), to: host.view)) == nil)
            host.view.userInterfaceLayoutDirection = .rightToLeft
            let resized = NSRect(x: field.minX, y: field.minY, width: field.width + 20, height: field.height), mirrored = NSRect(x: resized.width - scroll.maxX, y: scroll.minY, width: scroll.width, height: scroll.height)
            host.place(["field": .slot(resized, ["radius": 20])], transition: .immediate); host.updateTextEditor(frame: mirrored, textHeight: 18, transition: .immediate)
            XCTAssertTrue(host.fieldView.frame.minX == root.bounds.width - resized.maxX && sibling.superview === host.fieldView && sibling.frame == NSRect(x: 0, y: 0, width: 15, height: 15) && editor.scrollView.frame == mirrored && host.view.textInputResponder(id: "chat.input.text") === editor.responder)
        }
        for flipped in [false, true] {
            let (window, parent) = makeWindow(NSSize(width: 480, height: 300), flipped: flipped); defer { window.close() }
            let logical = CGRect(x: 12, y: flipped ? 214 : 16, width: 440, height: 70), editor = InputEditingSession(size: .zero), direct = try makeHost(frame: logical, textView: editor, in: parent)
            direct.view.allowsHitTest = { [weak direct, weak parent] in direct?.allowsHit(at: $0, viewport: parent?.bounds) ?? false }
            let field = CGRect(x: 35, y: 13, width: 290, height: 44)
            for height in [CGFloat(70), CGFloat(98)] {
                var f = logical; if flipped { f.origin.y -= height - logical.height }; f.size.height = height
                direct.placeComposer(frame: f, transition: .immediate); direct.setOverhang(42); direct.place(["field": .slot(field, ["radius": 18])], transition: .immediate)
                let y = flipped ? f.minY + field.minY : f.maxY - field.maxY, vp = direct.composerCanvasBounds, inside = CGPoint(x: vp.midX, y: vp.midY), history = CGPoint(x: vp.midX, y: vp.minY - 70)
                XCTAssertTrue(direct.composerFrame == f && direct.view.superview === parent && direct.view.textInputResponder(id: "chat.input.text") === editor.responder && direct.fieldView.convert(direct.fieldView.bounds, to: parent) == CGRect(x: f.minX + field.minX, y: y, width: field.width, height: field.height))
                XCTAssertTrue(direct.fieldContains(CGPoint(x: direct.fieldView.frame.midX, y: direct.fieldView.frame.midY)) && direct.allowsHit(at: inside, viewport: parent.bounds) && direct.view.hitTest(direct.view.convert(history, to: parent)) == nil && !direct.allowsHit(at: inside, viewport: .zero))
            }
        }
        do {
            let (first, root) = makeWindow(NSSize(width: 400, height: 120)), (second, other) = makeWindow(NSSize(width: 400, height: 120)); defer { first.close(); second.close() }
            let interactions = TextView_Interactions(); var pasted = false, copied: String?
            interactions.processPaste = { _ in pasted = true; return true }; interactions.processAttriburedCopy = { copied = $0.string; return true }
            let editor = InputEditingSession(size: .zero, interactions: interactions), host = try makeHost(frame: root.bounds, textView: editor, in: root)
            func place(_ w: CGFloat) { host.place(["field": .slot(NSRect(x: 18, y: 10, width: w, height: 84), ["radius": 20])], transition: .immediate); host.updateTextEditor(frame: NSRect(x: 12, y: 16, width: w - 24, height: 50), textHeight: 18, transition: .immediate) }
            place(300); XCTAssertTrue(first.makeFirstResponder(editor.responder))
            editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            for width: CGFloat in [350, 160, 380, 220, 350] { place(width)
                XCTAssertTrue(editor.hasMarkedText && first.firstResponder === editor.responder && editor.scrollView.superview === host.fieldView && host.fieldView.frame.width == width) }
            editor.unmarkText(); host.view.removeFromSuperview(); other.addSubview(host.view)
            XCTAssertTrue(second.firstResponder === editor.responder && editor.scrollView.superview === host.fieldView)
            let pb = NSPasteboard(name: NSPasteboard.Name("ComposerFieldTests.\(UUID().uuidString)")); defer { pb.releaseGlobally() }
            XCTAssertTrue(editor.inputViewProcessPastepoard(pb.platformPasteboard) && pasted && editor.inputViewCopyAttributedString(NSAttributedString(string: "synthetic draft")) && copied == "synthetic draft")
        }
    }

    func testConvertTooltipFollowsTheAnchorAndRearmsAfterLeaving() throws {
        UITestBootstrap.install()
        let parent = Window(contentRect: NSRect(x: -10_000, y: -10_000, width: 280, height: 200), styleMask: [.borderless], backing: .buffered, defer: false); parent.isReleasedWhenClosed = false
        let overlay = CompanionWindow(over: parent, margin: 120); overlay.attach(); defer { overlay.detach(); overlay.close(); parent.close() }
        let content = try XCTUnwrap(overlay.contentView), view = LoomView(document: try XCTUnwrap(ChatInputDocumentKinds.document("chat.input.recording.overlay")), frame: content.bounds, trust: .app)
        content.addSubview(view)
        view.runtime.handle("update", [.record(["w": .double(Double(content.bounds.width)), "h": .double(Double(content.bounds.height)), "m": .int(0), "tm": .int(0), "scale": .int(2), "ready": .bool(true), "cx": .int(200), "cy": .int(180), "anchor": .int(230), "dx": .int(0), "dy": .int(0), "state": .string("fixed"), "paused": .bool(false), "transcribing": .bool(false), "handedOff": .bool(false), "dismiss": .bool(false), "canPause": .bool(false), "canTranscribe": .bool(true), "lockness": .int(0), "tp": .int(0), "once": .bool(false), "pauseOn": .bool(true), "onceOn": .bool(true), "more": .string("voice"), "icons": .record([:]), "colors": .record(["text": .string("text"), "under": .string("white")])])])
        view.updateNow()
        let frame = view.rect(of: try XCTUnwrap(view.element(id: "transcribe"))), inside = CGPoint(x: frame.midX, y: frame.midY), outside = CGPoint(x: frame.minX - 5, y: frame.midY)
        var presenter: LoomView? = view, tooltip = ChatRecordingConvertTooltip(); let owner = NSObject()
        for w in [parent, overlay] { w.set(.mouseMoved, with: owner, priority: .modal) { [weak w] in guard let w else { return .rejected }; tooltip.update(at: $0.locationInWindow, in: w, presenter: presenter); return .invoked } }
        defer { parent.removeAllHandlers(for: owner); overlay.removeAllHandlers(for: owner) }
        var shown: [(anchor: InteractionContentAnchor.Region, alignment: LoomTextAlignment)] = []
        let prev = LoomTooltip.onShow; LoomTooltip.onShow = { shown.append(($0, $2)) }; defer { LoomTooltip.onShow = prev }
        func move(_ p: CGPoint, in w: Window) throws {
            let loc = w.convertPoint(fromScreen: overlay.convertPoint(toScreen: view.convert(p, to: nil)))
            w.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: loc, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
        }
        try move(outside, in: overlay); XCTAssertTrue(shown.isEmpty)
        try move(inside, in: parent); XCTAssertEqual(shown.count, 1)
        let first = try XCTUnwrap(shown.first)
        XCTAssertTrue(first.anchor.view === view && first.alignment == .leading); XCTAssertEqual(first.anchor.rect.midX, inside.x, accuracy: 0.5)
        try move(inside, in: overlay); XCTAssertEqual(shown.count, 1)
        try move(outside, in: overlay); try move(inside, in: overlay); XCTAssertEqual(shown.count, 2)
        presenter = nil; try move(outside, in: overlay); try move(inside, in: overlay); XCTAssertEqual(shown.count, 2)
    }
}
