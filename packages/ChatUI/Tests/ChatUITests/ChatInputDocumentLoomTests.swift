import AppKit
import InputDataUI
import InputTextView
import XCTest
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatInputDocumentLoomTests: XCTestCase {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    private static let bundledKinds: [String: String] = ChatInputDocumentKinds.ids

    func testEveryPartScreenIsBundledAndDrawnByTheRoot() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        url = url.appendingPathComponent("Sources/ChatUI/Loom/chat.input.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        for (id, kind) in Self.bundledKinds {
            XCTAssertNotNil(ChatInputDocumentKinds.document(id), id)
            XCTAssertTrue(source.contains("p.kind == \"\(kind)\""), kind)
        }
        XCTAssertFalse(source.contains("p.kind == \"lglass\""), "the root document draws no mirrored legacy glass")
    }

    func testProviderHandlersMatchTheScreenHandlers() throws {
        for (id, kind) in Self.bundledKinds {
            let document = try XCTUnwrap(ChatInputDocumentKinds.document(id), id)
            for handler in document.handlers where !handler.name.hasSuffix("Picked") && handler.name != "picked" {
                let runtime = LoomRuntime(document: document, trust: .app)
                var state: [String: Value] = [:]
                for slot in document.state { state[slot.name] = slot.initial }
                let arguments: [Value] = (0..<handler.parameters).map { index in
                    .record(LoomRecord(["probe": .int(index + 1), "showText": .bool(true), "text": .string("t\(index)"), "radius": .int(16), "rows": .list([])]))
                }
                XCTAssertTrue(runtime.handle(handler.name, arguments), "\(id) \(handler.name)")
                XCTAssertTrue(ChatInputPartHandlers.apply(kind: kind, name: handler.name, arguments: arguments, state: &state), "\(id) \(handler.name)")
                for slot in document.state {
                    XCTAssertEqual(state[slot.name], runtime.value(of: slot.name), "\(id) \(handler.name) \(slot.name)")
                }
            }
        }
    }

    func testPartScreenOutsideAnInputMaterializesItsOwnScreen() {
        let part = ChatInputDocumentPart(kind: "slowmode", state: ["s": .null], libraries: nil, images: nil, media: nil)
        XCTAssertTrue(part.handle("update", [.record(LoomRecord(["text": .string("0:42")]))]))
        XCTAssertEqual(part.state["s"], .record(LoomRecord(["text": .string("0:42")])))
        XCTAssertNil(part.anchor.hitTest(.zero))
    }

    func testMissingRecordingResourcePreventsMergedComposerAvailability() throws {
        let root = try XCTUnwrap(ChatInputDocumentKinds.document("chat.input"))
        let recording = try XCTUnwrap(ChatInputDocumentKinds.document(ChatInputDocumentKinds.recordingPanelID))
        var resources = ["chat.input": root]
        XCTAssertFalse(ChatInputDocumentKinds.hasRequiredDocuments { resources[$0] })
        resources[ChatInputDocumentKinds.recordingPanelID] = recording
        XCTAssertTrue(ChatInputDocumentKinds.hasRequiredDocuments { resources[$0] })
    }

    func testSendAndFieldButtonRecordsRecomputeIconGeometryAtTheNewBackingScale() throws {
        UITestBootstrap.install()
        let previousScale = System.backingScale
        defer {
            System.updateScaleFactor(previousScale)
        }
        System.updateScaleFactor(2)

        let size = NSSize(width: 64, height: 64)
        let frame = NSRect(origin: .zero, size: size)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let presentation = theme
        let image = presentation.icons.send_message_large
        let source = LoomScreenSource.screen(id: "chat.input.send", bundled: "")
        let send = try XCTUnwrap(ChatInputPartScreen(source, environment: environment, account: nil, frame: frame))
        XCTAssertNotNil(send.part)
        let driver = ChatInputSendLoomDriver(screen: send, images: ChatInputSendLoomImages(), record: .null, editing: false, capsule: .null, pressed: false, shown: true)
        let buttons = try XCTUnwrap(ChatInputFieldButtonsLoomHost(environment: environment, size: size, libraries: LoomLibraries([LoomTelegramLibraries.chatInputActions])))
        let button = ChatInputFieldButtonsLoomItem(id: "emoji", frame: frame, shown: true, image: image, hoverHighlight: false,
                                                  selected: false, press: 1, help: "", label: "Emoji", hoverOpen: false)
        for scale: CGFloat in [2, 1] {
            System.updateScaleFactor(scale)
            driver.update(editing: false, hidden: false, morph: false, sparkles: false, twinkle: false, theme: presentation, size: size)
            buttons.sync(items: [button], size: size, animated: false, transition: .immediate)
            guard case let .record(sendRecord)? = send.value(of: "s"),
                  case let .record(buttonState)? = buttons.screen.value(of: "s"),
                  case let .record(buttonRecord)? = buttonState["buttons"]?.asList?.first else {
                return XCTFail("Expected both icon records")
            }
            let width = Double(image.width) / Double(scale)
            let height = Double(image.height) / Double(scale)
            XCTAssertEqual(sendRecord["iconW"], .double(width))
            XCTAssertEqual(sendRecord["iconY"], .double((Double(size.height) - height) / 2))
            XCTAssertEqual(buttonRecord["iw"], .double(width))
            XCTAssertEqual(buttonRecord["iy"], .double((Double(size.height) - height) / 2))
        }
    }

    func testFieldButtonsKeepVisibilityMotionAndDeparturesThroughABatchedLayout() throws {
        UITestBootstrap.install()

        let frame = NSRect(x: 0, y: 0, width: 300, height: 64)
        let root = Flipped(frame: frame)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        let buttons = try XCTUnwrap(ChatInputFieldButtonsLoomHost(environment: environment, size: frame.size, libraries: LoomLibraries([LoomTelegramLibraries.chatInputActions])))
        buttons.screen.attach(to: host, role: "fieldbuttons")
        let part = try XCTUnwrap(buttons.screen.part)
        host.setPlacements(["fieldbuttons": ChatInputDocumentPlacement(frame: frame)], order: ["fieldbuttons"])
        func button(_ id: String, shown: Bool, x: CGFloat) -> ChatInputFieldButtonsLoomItem {
            .init(id: id, frame: NSRect(x: x, y: 0, width: 24, height: 24), shown: shown, image: nil,
                  hoverHighlight: false, selected: false, press: 1, help: "", label: id, hoverOpen: false)
        }
        func state() throws -> LoomRecord {
            if case let .record(row)? = host.rowForTesting(part.key), case let .record(slots)? = row["st"],
               case let .record(state)? = slots["s"] {
                return state
            }
            return try XCTUnwrap(nil as LoomRecord?, "Expected a rendered field-buttons record")
        }

        buttons.sync(items: [button("keyboard", shown: false, x: 0), button("scheduled", shown: true, x: 30)],
                     size: frame.size, animated: false, transition: .immediate)
        host.sync(motion: nil)
        host.batch {
            buttons.sync(items: [button("keyboard", shown: true, x: 0)], size: frame.size, animated: true, transition: .immediate)
            buttons.sync(items: [button("keyboard", shown: true, x: 10)], size: NSSize(width: 280, height: 64),
                         animated: false, transition: .immediate)
            host.sync(motion: nil)
        }
        let animated = try state()
        XCTAssertEqual(animated["anim"], .bool(true))
        XCTAssertEqual(animated["w"], .double(280))
        let records = try XCTUnwrap(animated["buttons"]?.asList)
        XCTAssertEqual(records.count, 2)
        XCTAssertNil(host.view.interactiveElement(at: NSPoint(x: 45, y: 10)))
        if case let .record(departure)? = records.last {
            XCTAssertEqual(departure["id"], .string("scheduled"))
            XCTAssertEqual(departure["state"], .string("gone"))
        } else {
            XCTFail("The scheduled button lost its departure")
        }

        buttons.sync(items: [button("keyboard", shown: true, x: 14)], size: NSSize(width: 270, height: 64),
                     animated: false, transition: .immediate)
        let immediate = try state()
        XCTAssertEqual(immediate["anim"], .bool(false))
        XCTAssertEqual(immediate["w"], .double(270))
        XCTAssertEqual(immediate["buttons"]?.asList?.count, 2)
    }

    func testSharedChipGlassUsesTheStripExitDurationInTheComposerAndScreenChrome() throws {
        UITestBootstrap.install()
        let frame = NSRect(x: 0, y: 0, width: 300, height: 64)
        let root = Flipped(frame: frame)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        let slot = ChatInputDocumentGlassSlot(id: "k1.glass.chip.example", frame: NSRect(x: 12, y: 4, width: 60, height: 24),
                                              radius: 12, motion: .immediate, visible: true, exitFade: ChatActionChipsLoom.fadeDuration)
        host.extraSlots = { [slot] in [slot] }
        host.sync(motion: nil)
        let element = try XCTUnwrap(host.view.element(id: slot.id))
        XCTAssertEqual(element.style.transition, "|fade/0.2")
        XCTAssertNil(host.view.interactiveElement(at: NSPoint(x: 25, y: 12)))
        let record = ChatScreenChromeHost.inputRecord(.init(id: slot.id, frame: slot.frame, radius: slot.radius,
                                                            transition: slot.transition, fadesOut: true), motion: .immediate)
        guard case let .record(chrome) = record else { return XCTFail("Expected a glass member record") }
        XCTAssertEqual(chrome["tr"], .string(element.style.transition))
        XCTAssertEqual(chrome["fadesOut"], .bool(true))

        host.extraSlots = nil
        host.sync(motion: nil)
        XCTAssertNil(host.view.element(id: slot.id))
        XCTAssertNotNil(host.view.element(id: "glass.group"))
    }

    func testReplacingAnOverlayRetiresOnlyItsOwnRenderedRowAndRoutesTapsToTheReplacement() throws {
        UITestBootstrap.install()
        let frame = NSRect(x: 0, y: 0, width: 320, height: 64)
        let root = Flipped(frame: frame)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        host.setPlacements(["selection": ChatInputDocumentPlacement(frame: frame)], order: ["selection"])

        var taps: [String] = []
        func makeSelection(_ name: String, x: CGFloat) -> ChatInputDocumentPart {
            let libraries = LoomLibraries([LoomTelegramLibraries.chatInputSelection])
            libraries.implementAction("chatInputSelection.tap") { args, _ in
                XCTAssertEqual(args.first?.asString, "delete")
                taps.append(name)
            }
            let button = LoomRecord(["w": .int(40), "h": .int(40), "x": .int(0), "y": .int(0), "alpha": .int(1), "enabled": .bool(true), "label": .string(name)])
            let state = Value.record(LoomRecord(["w": .int(40), "h": .int(40), "delete": .record(button)]))
            let part = ChatInputDocumentPart(kind: "selection", state: ["s": state], libraries: libraries, images: nil, media: nil)
            part.role = "selection"
            part.roleFrame = NSRect(x: x, y: 0, width: 40, height: 40)
            return part
        }
        func tap(at x: CGFloat, part: ChatInputDocumentPart) throws {
            let element = try XCTUnwrap(host.view.interactiveElement(at: NSPoint(x: x, y: 20)))
            XCTAssertEqual(element.style.id, part.prefix + "delete")
            let action = try XCTUnwrap(element.style.onTap)
            host.view.runtime.perform(action: action, on: element)
        }
        func retirementDurations(_ layer: CALayer) -> [Double] {
            let duration = layer.animation(forKey: "retire").map { [$0.duration] } ?? []
            return duration + (layer.sublayers ?? []).flatMap(retirementDurations)
        }

        let first = makeSelection("first", x: 0)
        host.attach(first, animated: false)
        host.sync(motion: nil)
        try tap(at: 20, part: first)

        var renders = 0
        let onUpdate = host.view.onUpdate
        host.view.onUpdate = { metrics in
            onUpdate?(metrics)
            renders += 1
        }
        let second = makeSelection("second", x: 80)
        host.detach(first, fade: 0.2)
        host.attach(second, animated: true)
        host.sync(motion: nil)
        XCTAssertEqual(renders, 2)
        XCTAssertNil(host.view.interactiveElement(at: NSPoint(x: 20, y: 20)))
        XCTAssertEqual(host.keysForTesting, [second.key])
        try tap(at: 100, part: second)

        let third = makeSelection("third", x: 160)
        host.detach(second, fade: 0.18)
        host.attach(third, animated: true)
        host.sync(motion: nil)
        XCTAssertNil(host.view.interactiveElement(at: NSPoint(x: 100, y: 20)))
        XCTAssertEqual(host.keysForTesting, [third.key])
        XCTAssertEqual(retirementDurations(try XCTUnwrap(host.view.layer)).sorted(), [0.18, 0.2])
        try tap(at: 180, part: third)
        XCTAssertEqual(taps, ["first", "second", "third"])
    }

    func testAttachMorphSourceSitsOnTheButtonThroughMovesPressAndRemoval() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        window.contentView = content
        let root = Flipped(frame: NSRect(x: 0, y: 248, width: 600, height: 52))
        content.addSubview(root)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)
        let slot = try XCTUnwrap(ChatInputButtonLoomSlot(environment: environment, role: "attach", frame: NSRect(x: 0, y: 0, width: 40, height: 40), image: nil, tappable: true, press: 0.9, label: "Attach"))
        slot.screen.attach(to: host, role: "attach")

        func place(_ frame: NSRect) {
            host.setPlacements(["attach": ChatInputDocumentPlacement(frame: frame)], order: ["attach"])
            host.sync(motion: nil)
            host.view.frame = root.bounds
            host.view.updateNow()
        }
        func inWindow(_ view: NSView?) -> NSRect? {
            view.map { $0.convert($0.bounds, to: nil) }
        }
        func rowAnchor() throws -> NSRect? {
            var legacy: ChatInputActionAnchor?
            let menu = try XCTUnwrap(slot.screen.menuAnchor)
            let anchor = ChatInputActionAnchor.place(&legacy, screen: slot.screen, rect: menu.bounds)
            defer { legacy?.removeFromSuperview() }
            return inWindow(anchor)
        }
        func send(_ type: NSEvent.EventType, _ point: NSPoint) {
            let p = host.view.convert(point, to: nil)
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { host.view.mouseDown(with: event) } else { host.view.mouseUp(with: event) }
        }

        var current: ChatInputActionAnchor?
        for frame in [NSRect(x: 10, y: 6, width: 40, height: 40), NSRect(x: 24, y: 2, width: 40, height: 40)] {
            place(frame)
            let anchor = try XCTUnwrap(slot.screen.placeAttachActionAnchor(&current))
            XCTAssertTrue(anchor.superview === host.view)
            XCTAssertEqual(inWindow(anchor), try rowAnchor())
        }

        let anchor = try XCTUnwrap(current)
        place(NSRect(x: 40, y: 6, width: 40, height: 40))
        XCTAssertEqual(inWindow(anchor), try rowAnchor(), "the anchor follows the button without being asked again")

        let center = NSPoint(x: 60, y: 26)
        send(.leftMouseDown, center)
        XCTAssertEqual(inWindow(slot.screen.placeAttachActionAnchor(&current)), try rowAnchor(), "a pressed button keeps its unscaled bounds")
        send(.leftMouseUp, center)

        slot.screen.detach()
        XCTAssertNil(anchor.superview)
        XCTAssertNil(slot.screen.placeAttachActionAnchor(&current))
        withExtendedLifetime(window) {}
    }

    func testPressingComposerButtonsPressesTheirChromeGlass() throws {
        try pressComposerButtons(chromeGlass: true)
    }

    func testPressingComposerButtonsPressesTheirOwnGlass() throws {
        try pressComposerButtons(chromeGlass: false)
    }

    private func pressComposerButtons(chromeGlass: Bool) throws {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        try XCTSkipIf(session?["CGSSessionScreenIsLocked"] as? Bool == true, "a press lifts the glass only in a visible window, and no window is visible while the login session is locked")
        UITestBootstrap.install()
        let size = NSSize(width: 600, height: 52)
        let root = Flipped(frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        window.contentView = content
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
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
        host.rendersOwnGlass = !chromeGlass

        func iconButton(_ role: String) -> ChatInputDocumentPart {
            let part = ChatInputDocumentPart(kind: "iconbutton", state: ["s": .record(LoomRecord([
                "icon": .string(role), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1), "role": .string(role),
            ]))], libraries: nil, images: nil, media: nil)
            part.role = role
            host.attach(part, animated: false)
            return part
        }
        let attach = iconButton("attach")
        let sendButton = iconButton("send")
        let frames: [ChatInputRootGlassLoomHost.Slot: NSRect] = [
            .attach: NSRect(x: 10, y: 6, width: 40, height: 40),
            .voice: NSRect(x: 550, y: 6, width: 40, height: 40),
        ]
        host.setPlacements(["glass": ChatInputDocumentPlacement(frame: root.bounds), "attach": ChatInputDocumentPlacement(frame: frames[.attach]!), "send": ChatInputDocumentPlacement(frame: frames[.voice]!)], order: ["glass", "attach", "send"])
        host.sync(motion: nil)
        host.view.frame = root.bounds
        host.view.updateNow()
        for (slot, frame) in frames {
            rootGlass.set(slot, frame: frame, hidden: false, motion: .immediate)
        }
        rootGlass.commit()
        host.sync(motion: nil)
        host.view.updateNow()
        chrome.update(inputGlass: frames.map { .init(id: $0.key.id, frame: $0.value.offsetBy(dx: 0, dy: 248), radius: 20) }, motion: .immediate)

        func send(_ type: NSEvent.EventType, _ point: NSPoint) {
            let p = host.view.convert(point, to: nil)
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: host.view.mouseDown(with: event)
            case .leftMouseDragged: host.view.mouseDragged(with: event)
            default: host.view.mouseUp(with: event)
            }
        }
        func glass(_ slot: ChatInputRootGlassLoomHost.Slot) throws -> CATransform3D {
            let view = chromeGlass ? chrome.glassView : host.view
            var found: Element?
            func visit(_ e: Element) {
                if found == nil, e.style.id == slot.id, e.style.backdrop != .null { found = e }
                e.children.forEach(visit)
            }
            visit(view.runtime.root)
            return try XCTUnwrap(found?.renderObject as? CALayer, "\(slot)").transform
        }
        func contentTransforms(_ part: ChatInputDocumentPart) -> [CATransform3D] {
            [part.prefix + "box", part.prefix + "button"].compactMap { (host.view.element(id: $0)?.renderObject as? CALayer)?.transform }
        }
        for (part, slot) in [(attach, ChatInputRootGlassLoomHost.Slot.attach), (sendButton, .voice)] {
            let frame = frames[slot]!
            let center = NSPoint(x: frame.midX, y: frame.midY)
            XCTAssertTrue(CATransform3DIsIdentity(try glass(slot)), "\(slot)")
            send(.leftMouseDown, center)
            let lifted = try glass(slot)
            XCTAssertEqual(lifted.m11, 1 + 4 / 40, accuracy: 0.001)
            send(.leftMouseDragged, NSPoint(x: center.x + 1, y: center.y))
            let stretched = try glass(slot)
            XCTAssertGreaterThan(stretched.m41, 0, "\(slot)")
            XCTAssertTrue(contentTransforms(part).allSatisfy(CATransform3DIsIdentity), "\(slot)")
            send(.leftMouseUp, center)
            XCTAssertTrue(CATransform3DIsIdentity(try glass(slot)), "\(slot)")
        }
        withExtendedLifetime((window, chrome, rootGlass)) {}
    }

    func testMotionFollowsAnInFlightMove() {
        let root = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 120))
        root.wantsLayer = true
        let child = Flipped(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        child.wantsLayer = true
        root.addSubview(child)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: child.layer!.position)
        animation.toValue = NSValue(point: NSPoint(x: 120, y: 60))
        animation.duration = 0.2
        child.layer?.add(animation, forKey: "position")
        XCTAssertEqual(ChatInputDocumentGeometry.motion(of: child, upTo: root)?.duration ?? 0, 0.2, accuracy: 0.0001)
    }

    func testMotionKeepsLegacyCurves() {
        let ease = CABasicAnimation(keyPath: "position")
        ease.duration = 0.3
        ease.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let motion = ChatInputDocumentMotion.of(ease, now: 0)
        XCTAssertEqual(motion?.duration, 0.3)
        XCTAssertEqual(motion?.curve, ChatInputDocumentMotion.curve(CAMediaTimingFunction(name: .easeOut)))
        XCTAssertTrue(motion?.curve.hasPrefix("cubic-bezier(") == true)
        XCTAssertEqual(ChatInputDocumentMotion(.animated(duration: 0.2, curve: .easeOut)), ChatInputDocumentMotion(duration: 0.2, curve: "easeOut"))
        XCTAssertEqual(ChatInputDocumentMotion(.immediate).duration, 0)
    }

    func testGlassDragLiftsStretchesAndReleases() {
        let drag = ChatInputGlassDrag()
        var calls: [(Bool, LoomGlassPressMotion)] = []
        drag.press = { transform, motion in calls.append((transform != nil, motion)) }
        drag.drag(4, 2, false)
        drag.drag(8, 3, false)
        drag.drag(8, 3, true)
        XCTAssertEqual(calls.map(\.1), [.liftOn, .immediate, .immediate, .liftOff])
        XCTAssertEqual(calls.map(\.0), [true, true, true, false])
    }

    func testLayoutConvertsLegacyContainerAndFieldFormulas() {
        XCTAssertEqual(ChatInputDocumentLayout.container(NSRect(x: 62, y: 12, width: 464, height: 40), height: 120), NSRect(x: 62, y: 68, width: 464, height: 40))
        XCTAssertEqual(ChatInputDocumentLayout.field(NSRect(x: 12, y: 0, width: 400, height: 40), in: NSRect(x: 62, y: 12, width: 464, height: 40), height: 120), NSRect(x: 74, y: 68, width: 400, height: 40))
        let collapsed = ChatInputDocumentLayout.attachButtons(NSRect(x: 12, y: 12, width: 40, height: 40), height: 120, expanded: false)
        XCTAssertEqual(collapsed.attach, NSRect(x: 12, y: 68, width: 40, height: 40))
        XCTAssertEqual(collapsed.ai, collapsed.attach)
        let expanded = ChatInputDocumentLayout.attachButtons(NSRect(x: 12, y: 12, width: 40, height: ChatInputAttachMenu.expandedHeight), height: 120, expanded: true)
        XCTAssertEqual(expanded.attach, NSRect(x: 12, y: 68, width: 40, height: 40))
        XCTAssertEqual(expanded.ai, NSRect(x: 12, y: 120 - 12 - ChatInputAttachMenu.expandedHeight, width: 40, height: 40))
    }

    private func rootInput(keyboardShown: Bool = false, bottomHeight: CGFloat = 0, botMenu: (size: NSSize, pill: NSRect)? = nil, hasChips: Bool = false, inField: Bool = false, contentHeight: CGFloat = 40) -> ChatInputRootLoomLayout.Input {
        ChatInputRootLoomLayout.Input(width: 600, keyboardShown: keyboardShown, bottomHeight: bottomHeight, contentHeight: contentHeight, edge: 12, gap: 10, inputBottomInset: 12, glassBottomMargin: 12, keyboardInset: 3, keyboardSide: 13, botMenu: botMenu, attachSize: NSMakeSize(40, 40), hasChips: hasChips, inField: inField, sendSize: NSMakeSize(40, 40), fieldInset: 4, fieldHeight: 32, chipsHeight: 38)
    }

    private func assertSame(_ lhs: ChatInputRootLoomLayout.Frames, _ rhs: ChatInputRootLoomLayout.Frames, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.keyboardGlass, rhs.keyboardGlass, file: file, line: line)
        XCTAssertEqual(lhs.bottom, rhs.bottom, file: file, line: line)
        XCTAssertEqual(lhs.content, rhs.content, file: file, line: line)
        XCTAssertEqual(lhs.botMenu, rhs.botMenu, file: file, line: line)
        XCTAssertEqual(lhs.attach, rhs.attach, file: file, line: line)
        XCTAssertEqual(lhs.field, rhs.field, file: file, line: line)
        XCTAssertEqual(lhs.send, rhs.send, file: file, line: line)
        XCTAssertEqual(lhs.attachGlass, rhs.attachGlass, file: file, line: line)
        XCTAssertEqual(lhs.textGlass, rhs.textGlass, file: file, line: line)
        XCTAssertEqual(lhs.voiceGlass, rhs.voiceGlass, file: file, line: line)
        XCTAssertEqual(lhs.botMenuGlass, rhs.botMenuGlass, file: file, line: line)
        XCTAssertEqual(lhs.keyboardGhost, rhs.keyboardGhost, file: file, line: line)
    }

    func testSwiftRootLayoutMatchesTheLoomRootLayout() throws {
        let layout = try XCTUnwrap(ChatInputRootLoomLayout())
        let inputs = [
            rootInput(),
            rootInput(keyboardShown: true, bottomHeight: 120),
            rootInput(bottomHeight: 120),
            rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 0, y: 0, width: 80, height: 40))),
            rootInput(hasChips: true),
            rootInput(inField: true),
            rootInput(hasChips: true, inField: true),
        ]
        for input in inputs {
            assertSame(ChatInputDocumentLayout.root(input), try XCTUnwrap(layout.frames(input)))
        }
    }

    func testNativeEditorAndHistoryFollowTheResolvedField() throws {
        UITestBootstrap.install()
        let root = NSView(frame: NSMakeRect(0, 0, 600, 80))
        let field = ChatInputDocumentFieldHost(frame: .zero)
        let editor = UITextView(frame: .zero)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: editor, fieldHost: field))
        root.addSubview(host.view)
        let layout = ChatInputRootLoomLayout(document: host.screen.document, trust: host.screen.trust)
        for (inset, height, history): (CGFloat, CGFloat, CGFloat) in [(12, 40, 60), (8, 36, 52)] {
            var input = rootInput(contentHeight: height)
            input.inputBottomInset = inset
            input.edge = inset
            input.attachSize = NSSize(width: height, height: height)
            let resolved = try XCTUnwrap(layout.frames(input))
            let target = ChatInputDocumentLayout.container(resolved.field, height: root.bounds.height)
            host.place(["field": ChatInputDocumentPlacement(frame: target)], order: ["field"], transition: .immediate)
            let element = try XCTUnwrap(host.view.element(id: "chat.input.text"))
            XCTAssertTrue(host.view.nativeView(for: element) === field)
            XCTAssertTrue(editor.isDescendant(of: field))
            XCTAssertEqual(field.frame, target)
            XCTAssertEqual(ChatHistoryBottomRowItem.bottomInset(showsInput: true, inputTop: root.bounds.height - field.frame.minY), history)
        }
    }

    func testRootLayoutInputEqualityValueAndCaching() throws {
        let base = rootInput()
        XCTAssertEqual(base, rootInput())

        var changed = base
        changed.width = 620
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.keyboardShown = true
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.bottomHeight = 100
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.contentHeight = 56
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.edge = 14
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.gap = 8
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.inputBottomInset = 16
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.glassBottomMargin = 10
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.keyboardInset = 5
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.keyboardSide = 15
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.attachSize = NSMakeSize(40, 84)
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.hasChips = true
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.inField = true
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.sendSize = NSMakeSize(44, 40)
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.fieldInset = 6
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.fieldHeight = 36
        XCTAssertNotEqual(base, changed)

        changed = base
        changed.chipsHeight = 42
        XCTAssertNotEqual(base, changed)

        let zeroBot = rootInput(botMenu: (.zero, .zero))
        XCTAssertNotEqual(base, zeroBot)
        XCTAssertEqual(zeroBot, rootInput(botMenu: (.zero, .zero)))

        let menu = rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 2, y: 3, width: 80, height: 34)))
        XCTAssertEqual(menu, rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 2, y: 3, width: 80, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(92, 40), NSRect(x: 2, y: 3, width: 80, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(90, 42), NSRect(x: 2, y: 3, width: 80, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 4, y: 3, width: 80, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 2, y: 5, width: 80, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 2, y: 3, width: 82, height: 34))))
        XCTAssertNotEqual(menu, rootInput(botMenu: (NSMakeSize(90, 40), NSRect(x: 2, y: 3, width: 80, height: 36))))

        guard case let .record(record) = menu.value else {
            return XCTFail("Expected a LoomRecord")
        }
        XCTAssertEqual(record.count, 26)
        XCTAssertEqual(record["w"], .double(600))
        XCTAssertEqual(record["hasBotMenu"], .bool(true))
        XCTAssertEqual(record["botW"], .double(90))
        XCTAssertEqual(record["botH"], .double(40))
        XCTAssertEqual(record["botPillX"], .double(2))
        XCTAssertEqual(record["botPillY"], .double(3))
        XCTAssertEqual(record["botPillW"], .double(80))
        XCTAssertEqual(record["botPillH"], .double(34))
        XCTAssertEqual(record["chipsH"], .double(38))

        let layout = try XCTUnwrap(ChatInputRootLoomLayout())
        let first = try XCTUnwrap(layout.frames(base))
        let cached = try XCTUnwrap(layout.frames(base))
        XCTAssertEqual(first, cached)
        XCTAssertNil(first.botMenu)
        let withMenu = try XCTUnwrap(layout.frames(menu))
        XCTAssertNotEqual(first, withMenu)
        XCTAssertNotNil(withMenu.botMenu)
        XCTAssertEqual(withMenu, try XCTUnwrap(layout.frames(menu)))
    }

    private func fieldInput(accessoryShown: Bool = true, sendAs: Bool = false, hasChips: Bool = false, staged: Bool = false, expand: Bool = false) -> ChatInputDocumentLayout.Field {
        let accessory: CGFloat = accessoryShown ? 10 + 36 : 0
        return ChatInputDocumentLayout.Field(width: 460, contentWidth: 460, contentHeight: 40 + accessory, textSize: NSMakeSize(380, 40), accessorySize: NSMakeSize(452, 36), accessoryShown: accessoryShown, replyAccessoryHeight: accessory, accessoryHeight: accessory + (staged ? ChatInputStagedFilesView.height : 0), staged: staged, sendAs: sendAs, richDraftHeight: nil, richDraftSlot: 40, expand: expand ? ChatInputDocumentExpandButton.size : nil, entertainment: NSMakeSize(40, 40), hasChips: hasChips, inField: false, sendSize: NSMakeSize(40, 40))
    }

    func testFieldLayoutKeepsLegacyTextFieldContainerFormulas() {
        let shown = ChatInputDocumentLayout.field(fieldInput())
        XCTAssertEqual(shown.accessory, NSRect(x: 5, y: 5, width: 452, height: 36))
        XCTAssertEqual(shown.text, NSRect(x: 12, y: 46, width: 380, height: 40))
        XCTAssertEqual(shown.actions, NSRect(x: 0, y: 46, width: 460, height: 40))
        XCTAssertEqual(shown.sendAs, NSRect(x: 3, y: 46 + 40 - 37, width: 34, height: 34))
        XCTAssertNil(shown.chips)
        let hidden = ChatInputDocumentLayout.field(fieldInput(accessoryShown: false))
        XCTAssertEqual(hidden.accessory, NSRect(x: 5, y: -36, width: 452, height: 36))
        let sendAs = ChatInputDocumentLayout.field(fieldInput(accessoryShown: false, sendAs: true))
        XCTAssertEqual(sendAs.sendAs, NSRect(x: 3, y: 3, width: 34, height: 34))
        XCTAssertEqual(sendAs.text.minX, 12 + 37)
        let chips = ChatInputDocumentLayout.field(fieldInput(accessoryShown: false, hasChips: true))
        XCTAssertEqual(chips.chips, NSRect(x: 4, y: 40, width: 460 - 8 - 40 - ChatInputSendModel.fieldInset, height: ChatInputChipsView.height))
        XCTAssertEqual(chips.actions, NSRect(x: 0, y: 40 + (ChatInputChipsView.height - 40) / 2, width: 460 - 4 - 40 - ChatInputSendModel.fieldInset, height: 40))
        let staged = ChatInputDocumentLayout.field(fieldInput(staged: true))
        XCTAssertEqual(staged.staged, NSRect(x: 2, y: 46, width: 456, height: ChatInputStagedFilesView.height))
        let expand = ChatInputDocumentLayout.field(fieldInput(accessoryShown: false, expand: true))
        XCTAssertEqual(expand.expand, NSRect(x: 460 - ChatInputSendModel.fieldInset - 20 - 12, y: 8, width: 24, height: 24))
    }

    func testAnimatedAccessoryEntryKeepsAttachAlignedAndPublishesTheDismissTarget() throws {
        UITestBootstrap.install()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(host.view)

        let libraries = LoomLibraries([LoomTelegramLibraries.chatAccessory])
        var dismissals = 0
        libraries.implementAction("chatAccessory.dismiss") { _, _ in dismissals += 1 }
        let initial: Value = .record(LoomRecord(["content": .string(""), "dismiss": .string(""), "thumb": .string(""), "progress": .string("")]))
        let accessory = ChatInputDocumentPart(kind: "accessory", state: ["acc": initial], libraries: libraries, images: nil, media: nil)
        let attach = ChatInputDocumentPart(kind: "iconbutton", state: ["s": .record(LoomRecord([
            "icon": .string("attach"), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1),
        ]))], libraries: nil, images: nil, media: nil)
        accessory.role = "accessory"
        attach.role = "attach"
        host.attach(accessory, animated: false)
        host.attach(attach, animated: false)

        func place(shown: Bool, start: Bool, transition: ContainedViewLayoutTransition) -> [String: ChatInputDocumentPlacement] {
            let contentHeight: CGFloat = shown ? 86 : 40
            root.setFrameSize(NSSize(width: 600, height: contentHeight + 12))
            let field = ChatInputDocumentLayout.field(fieldInput(accessoryShown: shown))
            let layout = ChatInputDocumentLayout.root(rootInput(inField: true, contentHeight: contentHeight))
            var extras = ChatInputDocumentLayout.Extras()
            extras.accessoryShown = shown
            if start { extras.accessoryStart = field.accessory.offsetBy(dx: 0, dy: -field.accessory.maxY) }
            let placements = ChatInputDocumentLayout.placements(size: root.bounds.size, root: layout, field: field,
                                                                  visibility: ChatInputDocumentLayout.Visibility(), extras: extras)
            host.place(placements, order: ChatInputDocumentLayout.order, transition: transition)
            return placements
        }

        func spans(_ text: String) -> Value {
            .list([.record(LoomRecord(["text": .string(text), "size": .int(13)]))])
        }

        func record(title: String, preview: String, hasTap: Bool) -> Value {
            let content = LoomRecord([
                "line": .string("line"), "lineX": .int(10), "lineY": .int(0), "lineH": .int(36),
                "header": spans(title), "headerX": .int(18), "headerY": .int(2), "headerW": .int(160),
                "message": spans(preview), "messageX": .int(18), "messageY": .int(19), "messageW": .int(160),
                "poll": .string(""), "quote": .string(""), "label": .string(title + ". " + preview),
            ])
            return .record(LoomRecord([
                "width": .int(452), "height": .int(36), "dismiss": .string("dismiss"), "dismissX": .int(434),
                "dismissY": .int(12), "dismissW": .int(12), "dismissH": .int(12), "dismissLabel": .string("Dismiss"),
                "hasTap": .bool(hasTap), "content": .record(content), "thumb": .string(""), "progress": .string(""),
            ]))
        }

        func elements(in root: Element) -> [Element] {
            [root] + root.children.flatMap(elements)
        }

        let motion: ContainedViewLayoutTransition = .animated(duration: 0.2, curve: .easeOut)
        _ = place(shown: false, start: false, transition: .immediate)
        for (title, preview, hasTap) in [("Edit Message", "Original text", false), ("Reply to Alice", "An earlier message", true), ("Forward Message", "Text to forward", false)] {
            var firstRenderedFrame: NSRect?
            accessory.onRender = { [weak accessory, weak host] in
                guard let accessory, let host, firstRenderedFrame == nil,
                      let panel = host.view.element(id: accessory.prefix + "panel") else { return }
                firstRenderedFrame = host.view.absoluteFrame(panel)
            }
            var placements: [String: ChatInputDocumentPlacement] = [:]
            host.batch {
                XCTAssertTrue(accessory.handle("update", [record(title: title, preview: preview, hasTap: hasTap)]))
                placements = place(shown: true, start: true, transition: motion)
                _ = place(shown: true, start: false, transition: motion)
            }

            let attachBox = try XCTUnwrap(host.view.element(id: attach.prefix + "box"))
            let attachFrame = try XCTUnwrap(placements["attach"]?.frame)
            XCTAssertEqual(host.view.absoluteFrame(attachBox), attachFrame)
            XCTAssertEqual(attachFrame.maxY, root.bounds.height - 12)

            let accessoryBox = try XCTUnwrap(host.view.element(id: accessory.prefix + "box"))
            let accessoryFrame = try XCTUnwrap(placements["accessory"]?.frame)
            XCTAssertEqual(host.view.absoluteFrame(accessoryBox), accessoryFrame)
            XCTAssertEqual(firstRenderedFrame?.minY, accessoryFrame.minY)
            let panel = try XCTUnwrap(host.view.element(id: accessory.prefix + "panel"))
            XCTAssertEqual(panel.style.accessibilityLabel, title + ". " + preview)
            XCTAssertEqual(panel.style.tapOnPress, !hasTap)
            XCTAssertNotNil(panel.style.onLongPress)
            let children = elements(in: accessoryBox)
            let line = try XCTUnwrap(children.first { $0.kind == .image && $0.style.image == "line" })
            XCTAssertEqual(host.view.absoluteFrame(line), NSRect(x: accessoryFrame.minX + 10, y: accessoryFrame.minY, width: 2, height: 36))
            XCTAssertEqual(children.filter { $0.kind == .text }.map(\.style.spans), [spans(title), spans(preview)])
            let dismiss = try XCTUnwrap(host.view.element(id: accessory.prefix + "dismiss"))
            let dismissFrame = host.view.absoluteFrame(dismiss)
            XCTAssertEqual(dismissFrame.origin, NSPoint(x: accessoryFrame.minX + 434, y: accessoryFrame.minY + 12))
            host.view.runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)

            accessory.onRender = nil
            host.batch {
                XCTAssertTrue(accessory.handle("update", [initial]))
                _ = place(shown: false, start: false, transition: motion)
            }
            XCTAssertNil(host.view.element(id: accessory.prefix + "dismiss"))
        }
        XCTAssertEqual(dismissals, 3)
    }

    func testAFirstBotKeyboardEntersFromItsZeroHeightViewportAndGrowsWithItsGlass() {
        let size = NSMakeSize(600, 64)
        let closed = NSRect(x: 16, y: 12, width: 568, height: 0)
        let open = NSRect(x: 16, y: 15, width: 568, height: 120)
        XCTAssertEqual(ChatInputDocumentLayout.keyboardStart(previous: closed, next: open, animated: true), closed)
        XCTAssertNil(ChatInputDocumentLayout.keyboardStart(previous: closed, next: open, animated: false))
        XCTAssertNil(ChatInputDocumentLayout.keyboardStart(previous: nil, next: open, animated: true))
        XCTAssertNil(ChatInputDocumentLayout.keyboardStart(previous: open.offsetBy(dx: 0, dy: -150), next: open, animated: true))
        XCTAssertNil(ChatInputDocumentLayout.keyboardStart(previous: open, next: closed, animated: true))
        XCTAssertEqual(ChatInputDocumentLayout.keyboardStart(previous: closed, next: open, animated: true, grown: 132), closed.offsetBy(dx: 0, dy: 132))
        XCTAssertEqual(ChatInputDocumentLayout.container(closed.offsetBy(dx: 0, dy: 132), height: 64 + 132), ChatInputDocumentLayout.container(closed, height: 64))
        var extras = ChatInputDocumentLayout.Extras()
        extras.keyboardStart = closed
        let placed = ChatInputDocumentLayout.placements(size: size, root: ChatInputDocumentLayout.root(rootInput()), field: ChatInputDocumentLayout.field(fieldInput()), visibility: ChatInputDocumentLayout.Visibility(), extras: extras)
        XCTAssertEqual(placed["keyboard"]?.start, ChatInputDocumentLayout.container(closed, height: size.height))
    }

    func testAGrowingInputDocumentStartsLowByItsGrowthSoItsBottomPartsStayAndItsTopRises() throws {
        let layer = CALayer()
        let motion = ChatInputDocumentMotion(duration: 0.2, curve: "easeOut")
        ChatInputDocumentGeometry.followGrowth(layer, from: NSRect(x: 0, y: 0, width: 600, height: 64), to: NSRect(x: 0, y: 0, width: 600, height: 84), flippedParent: false, motion: motion)
        let key = try XCTUnwrap(layer.animationKeys()?.first)
        let animation = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation)
        XCTAssertEqual(animation.keyPath, "position")
        XCTAssertTrue(animation.isAdditive)
        XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, NSPoint(x: 0, y: -20))
        XCTAssertEqual((animation.toValue as? NSValue)?.pointValue, .zero)
        XCTAssertEqual(animation.duration, 0.2)
        XCTAssertEqual(animation.timingFunction, CAMediaTimingFunction(name: .easeOut))

        let shrinking = CALayer()
        ChatInputDocumentGeometry.followGrowth(shrinking, from: NSRect(x: 0, y: 0, width: 600, height: 84), to: NSRect(x: 0, y: 0, width: 600, height: 64), flippedParent: false, motion: motion)
        let shrink = try XCTUnwrap(shrinking.animationKeys()?.first.flatMap { shrinking.animation(forKey: $0) as? CABasicAnimation })
        XCTAssertEqual((shrink.fromValue as? NSValue)?.pointValue, NSPoint(x: 0, y: 20))

        let still = CALayer()
        ChatInputDocumentGeometry.followGrowth(still, from: NSRect(x: 0, y: 0, width: 600, height: 64), to: NSRect(x: 0, y: 0, width: 600, height: 84), flippedParent: false, motion: ChatInputDocumentMotion(duration: 0, curve: "easeOut"))
        ChatInputDocumentGeometry.followGrowth(still, from: .zero, to: NSRect(x: 0, y: 0, width: 600, height: 84), flippedParent: false, motion: motion)
        XCTAssertNil(still.animationKeys())
    }

    func testNavigationHeaderKeepsTheComposerCanvasSteady() throws {
        UITestBootstrap.install()
        let size = NSSize(width: 600, height: 600)
        let window = NSWindow(contentRect: size.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let content = Flipped(frame: size.bounds)
        let chat = Flipped(frame: content.bounds)
        let inputHeight: CGFloat = 52
        let input = NSView(frame: NSRect(x: 0, y: size.height - inputHeight, width: size.width, height: inputHeight))
        window.contentView = content
        content.addSubview(chat)
        chat.addSubview(input)
        input.wantsLayer = true

        let field = ChatInputDocumentFieldHost(frame: .zero)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let document = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: input, textView: UITextView(frame: .zero), fieldHost: field))
        input.addSubview(document.view)
        let placements = ["field": ChatInputDocumentPlacement(frame: NSRect(x: 62, y: 0, width: 476, height: 40))]
        document.place(placements, transition: .immediate)
        let initialCanvas = document.view.frame
        let initialField = field.frame
        XCTAssertEqual(initialCanvas.height, size.height)

        for headerHeight: CGFloat in [52, 0] {
            chat.frame = NSRect(x: 0, y: headerHeight, width: size.width, height: size.height - headerHeight)
            input.frame.origin.y = chat.bounds.height - inputHeight
            document.place(placements, transition: .animated(duration: 0.2, curve: .easeOut))

            XCTAssertEqual(document.view.frame, initialCanvas)
            XCTAssertEqual(field.frame, initialField)
            XCTAssertFalse(try XCTUnwrap(document.view.layer).animationKeys()?.contains { $0.hasPrefix("growth") } ?? false)
        }

        window.setContentSize(NSSize(width: size.width, height: 480))
        document.place(placements, transition: .immediate)
        XCTAssertEqual(document.view.frame.height, 480)
        XCTAssertEqual(field.frame.minY, initialField.minY - 120)
    }

    private static func drawnOrigin(_ layer: CALayer, upTo top: CALayer, start: Bool) -> CGPoint? {
        var origin = layer.convert(layer.bounds, to: top).origin
        var current: CALayer? = layer
        while let l = current, l !== top {
            guard let parent = l.superlayer else { return nil }
            if start {
                for key in l.animationKeys() ?? [] {
                    guard let animation = l.animation(forKey: key) as? CABasicAnimation, animation.keyPath == "position",
                          let from = (animation.fromValue as? NSValue)?.pointValue else { continue }
                    let moved = animation.isAdditive ? CGPoint(x: l.position.x + from.x, y: l.position.y + from.y) : from
                    let model = parent.convert(l.position, to: top)
                    let drawn = parent.convert(moved, to: top)
                    origin.x += drawn.x - model.x
                    origin.y += drawn.y - model.y
                }
            }
            current = parent
        }
        return origin
    }

    func testAComposerLaidOutBeforeItsWindowKeepsItsGlassAndSendStillOnTheFirstLayoutThere() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 600, height: 1000))
        content.wantsLayer = true
        window.contentView = content
        let panel = Flipped(frame: NSRect(x: 0, y: 300, width: 600, height: 600))
        panel.wantsLayer = true
        let inputHeight: CGFloat = 92
        let input = NSView(frame: NSRect(x: 0, y: panel.bounds.height - inputHeight, width: 600, height: inputHeight))
        input.wantsLayer = true
        panel.addSubview(input)

        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let field = ChatInputDocumentFieldHost(frame: .zero)
        let document = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: input, textView: UITextView(frame: .zero), fieldHost: field))
        input.addSubview(document.view)
        let rootGlass = try XCTUnwrap(ChatInputRootGlassLoomHost(environment: environment, size: input.bounds.size, chatTheme: theme))
        rootGlass.screen.attach(to: document, role: "glass")
        let send = ChatInputDocumentPart(kind: "iconbutton", state: ["s": .record(LoomRecord([
            "icon": .string("send"), "iw": .int(24), "ih": .int(24), "tap": .bool(true), "press": .int(1), "role": .string("send"),
        ]))], libraries: nil, images: nil, media: nil)
        send.role = "send"
        document.attach(send, animated: false)

        let spring = ChatInputRootGlassLoomHost.Motion.fieldSpring
        let card = NSRect(x: 12, y: 12, width: 576, height: 80)
        func layout(_ transition: ContainedViewLayoutTransition) {
            rootGlass.layout(size: input.bounds.size)
            rootGlass.set(.text, frame: card, hidden: false, motion: spring)
            rootGlass.commit()
            var sendPlacement = ChatInputDocumentPlacement(frame: ChatInputDocumentLayout.container(NSRect(x: 544, y: 16, width: 40, height: 32), height: inputHeight))
            sendPlacement.motion = ChatInputDocumentMotion(duration: spring.duration, curve: spring.curve)
            document.place([
                "glass": ChatInputDocumentPlacement(frame: ChatInputDocumentLayout.container(rootGlass.view.frame, height: inputHeight)),
                "field": ChatInputDocumentPlacement(frame: ChatInputDocumentLayout.container(card, height: inputHeight), clip: ChatInputDocumentLayout.container(card, height: inputHeight), radius: 20),
                "send": sendPlacement,
            ], order: ["glass", "field", "send"], transition: transition)
            document.view.updateNow()
        }
        func layers() throws -> (glass: CALayer, send: CALayer, field: CALayer) {
            var glass: CALayer?
            func visit(_ e: Element) {
                if glass == nil, e.style.id == "glass.text", e.style.backdrop != .null { glass = e.renderObject as? CALayer }
                e.children.forEach(visit)
            }
            visit(document.view.runtime.root)
            let box = try XCTUnwrap(document.view.element(id: send.prefix + "box")?.renderObject as? CALayer)
            return (try XCTUnwrap(glass), box, try XCTUnwrap(field.layer))
        }
        func drawn(start: Bool) throws -> [CGPoint] {
            let top = try XCTUnwrap(panel.layer)
            let (glass, box, fieldLayer) = try layers()
            return try zip(["glass", "send", "field"], [glass, box, fieldLayer]).map { try XCTUnwrap(Self.drawnOrigin($1, upTo: top, start: start), $0) }
        }

        layout(.immediate)
        content.addSubview(panel)
        CATransaction.flush()
        let before = try drawn(start: false)

        layout(.animated(duration: 0.22, curve: .easeOut))
        XCTAssertEqual(document.view.frame.height, content.bounds.height)
        let start = try drawn(start: true)
        let end = try drawn(start: false)
        let (glass, box, fieldLayer) = try layers()
        for (index, name) in ["text glass", "send button", "text field"].enumerated() {
            XCTAssertEqual(start[index].y, before[index].y, accuracy: 0.5, "\(name) starts where it was drawn")
            XCTAssertEqual(end[index].y, before[index].y, accuracy: 0.5, "\(name) ends where it was drawn")
            let layer = [glass, box, fieldLayer][index]
            let moves = (layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CABasicAnimation)?.keyPath?.hasPrefix("position") == true }
            XCTAssertEqual(moves, [], "\(name) never moves with its own motion when only the window around the composer changed")
        }
        let documentMoves = (document.view.layer?.animationKeys() ?? []).filter { $0.hasPrefix("growth") }
        XCTAssertEqual(documentMoves, [], "the document takes the taller window at once instead of sliding against its parts")
        withExtendedLifetime((window, rootGlass)) {}
    }

    func testAFieldPlacedAgainInTheSameTurnAsTheInputGrowsKeepsNoMoveTowardItsEarlierPlace() throws {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        content.wantsLayer = true
        window.contentView = content
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
        root.wantsLayer = true
        content.addSubview(root)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let fieldHost = ChatInputDocumentFieldHost(frame: .zero)
        let host = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: fieldHost))
        root.addSubview(host.view)
        func field(_ frame: NSRect) -> [String: ChatInputDocumentPlacement] {
            ["field": ChatInputDocumentPlacement(frame: frame, radius: 20)]
        }
        let single = NSRect(x: 62, y: 0, width: 476, height: 40)
        host.place(field(single), order: ["field"], transition: .immediate)
        CATransaction.flush()
        XCTAssertNotNil(fieldHost.layer?.presentation())

        let grown = NSRect(x: 62, y: 0, width: 526, height: 458)
        host.place(field(grown.offsetBy(dx: 0, dy: -418)), order: ["field"], transition: .animated(duration: ChatInputSendModel.fieldMotionDuration, curve: .easeOut))
        root.frame.size.height = 470
        host.place(field(grown), order: ["field"], transition: .animated(duration: 0.2, curve: .easeOut))

        let layer = try XCTUnwrap(fieldHost.layer)
        XCTAssertEqual(host.overhang, content.bounds.height - root.frame.height, "the composer's canvas reserves the window viewport above the grown input")
        XCTAssertEqual(fieldHost.frame, grown.offsetBy(dx: 0, dy: host.overhang))
        for key in layer.animationKeys() ?? [] {
            let animation = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation)
            switch animation.keyPath {
            case "position":
                XCTAssertEqual((animation.toValue as? NSValue)?.pointValue, layer.position, key)
            case "bounds":
                XCTAssertEqual((animation.toValue as? NSValue)?.rectValue.size, layer.bounds.size, key)
            case "bounds.size.height":
                XCTAssertEqual((animation.toValue as? NSNumber).map { CGFloat($0.doubleValue) }, layer.bounds.height, key)
            default:
                break
            }
        }
        XCTAssertFalse(host.view.layer?.animationKeys()?.contains { $0.hasPrefix("growth") } == true, "a canvas that already spans the viewport does not grow with the input")
        withExtendedLifetime(window) {}
    }

    func testAStaleMoveIsDroppedAndALiveOneKept() {
        let layer = CALayer()
        layer.frame = NSRect(x: 62, y: 0, width: 526, height: 458)
        layer.anchorPoint = .zero
        layer.position = NSPoint(x: 62, y: 0)
        let stale = CABasicAnimation(keyPath: "position")
        stale.fromValue = NSValue(point: NSPoint(x: 62, y: 0))
        stale.toValue = NSValue(point: NSPoint(x: 62, y: -418))
        layer.add(stale, forKey: "position")
        let live = CABasicAnimation(keyPath: "bounds.size.height")
        live.fromValue = NSNumber(value: 40)
        live.toValue = NSNumber(value: 458)
        layer.add(live, forKey: "bounds.size.height")
        let additive = CABasicAnimation(keyPath: "position")
        additive.isAdditive = true
        additive.fromValue = NSValue(point: NSPoint(x: 0, y: -418))
        additive.toValue = NSValue(point: .zero)
        layer.add(additive, forKey: "growth")
        ChatInputDocumentGeometry.dropStaleMoves(layer)
        XCTAssertNil(layer.animation(forKey: "position"))
        XCTAssertNotNil(layer.animation(forKey: "bounds.size.height"))
        XCTAssertNotNil(layer.animation(forKey: "growth"))
    }

    func testPlacementsCarryLayoutVisibility() {
        let size = NSMakeSize(600, 64)
        let root = ChatInputDocumentLayout.root(rootInput())
        let field = ChatInputDocumentLayout.field(fieldInput(accessoryShown: false))
        var visibility = ChatInputDocumentLayout.Visibility()
        var extras = ChatInputDocumentLayout.Extras()
        extras.accessoryShown = false
        extras.sendStart = root.send.offsetBy(dx: -8, dy: 0)
        let shown = ChatInputDocumentLayout.placements(size: size, root: root, field: field, visibility: visibility, extras: extras)
        let fieldRect = ChatInputDocumentLayout.container(root.field, height: size.height)
        XCTAssertEqual(shown["field"]?.frame, fieldRect)
        XCTAssertEqual(shown["field"]?.radius, 20)
        XCTAssertEqual(shown["text"]?.frame, field.text.offsetBy(dx: fieldRect.minX, dy: fieldRect.minY))
        XCTAssertEqual(shown["text"]?.clip, fieldRect)
        XCTAssertEqual(shown["accessory"]?.opacity, 0)
        XCTAssertEqual(shown["attach"]?.frame, ChatInputDocumentLayout.attachButtons(root.attach.offsetBy(dx: root.content.minX, dy: root.content.minY), height: size.height, expanded: false).attach)
        XCTAssertEqual(shown["send"]?.start, ChatInputDocumentLayout.container(root.send.offsetBy(dx: -8, dy: 0), height: size.height))
        XCTAssertEqual(shown["keyboard"]?.radius, 16)
        XCTAssertNotNil(shown["ai"])
        XCTAssertNotNil(shown["sendas"])
        XCTAssertTrue(shown.values.allSatisfy { !$0.hidden })

        visibility.contentHidden = true
        visibility.fieldHidden = true
        let content = ChatInputDocumentLayout.placements(size: size, root: root, field: field, visibility: visibility, extras: extras)
        XCTAssertEqual(content["attach"]?.hidden, true)
        XCTAssertEqual(content["field"]?.hidden, true)
        XCTAssertEqual(content["text"]?.hidden, true)
        XCTAssertEqual(content["send"]?.hidden, false)

        visibility = ChatInputDocumentLayout.Visibility()
        visibility.hidden = true
        let hidden = ChatInputDocumentLayout.placements(size: size, root: root, field: field, visibility: visibility, extras: extras)
        XCTAssertTrue(hidden.values.allSatisfy { $0.hidden })

        visibility = ChatInputDocumentLayout.Visibility()
        visibility.opacity = 0
        visibility.fade = ChatInputDocumentMotion(duration: 0.08, curve: "linear")
        let morph = ChatInputDocumentLayout.placements(size: size, root: root, field: field, visibility: visibility, extras: extras)
        XCTAssertEqual(morph["send"]?.opacity, 0)
        XCTAssertEqual(morph["send"]?.fade, ChatInputDocumentMotion(duration: 0.08, curve: "linear"))
    }

    func testFieldHostIsFlipped() {
        XCTAssertTrue(ChatInputDocumentFieldHost(frame: .zero).isFlipped)
    }
}
