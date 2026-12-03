import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputButtonsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputActionsView: each in-field button (entertainments, shortcuts, keyboard, mute, gift, suggest post, scheduled, secret timer) keeps its native frame and draws its image centred at its backing size",
        "Hidden extra buttons spring to 0.2 (makeSpringAnimation, 0.3 s) and fade out over 0.2 s easeOut; removed scheduled or timer buttons shrink to 0.01 and fade over 0.2 s easeOut",
        "scaleOnClick buttons press to 1.03 and never dim; the others have no press feedback",
        "Entertainments highlights its icon on hover (highlightHovered) and while the sidebar is selected",
        "A click, a long press and a right click reach the native control with the button id",
        "The attach and AI icons draw centred in their button; only the AI slot owns the mouse",
        "The bot menu draws the accent fill (button inset by 3, radius 17) and the web app title at the text view's origin, fading the title in and out over 0.2 s",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func sourceURL(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.\(name).loom")
    }

    private func compile(_ name: String) throws -> Document {
        let source = try String(contentsOf: sourceURL(name), encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: chatInputLoomModules)
    }

    private func runtime(_ name: String) throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let libraries = chatInputCallRegistry { [weak sink] name, args in sink?.events.append((name, args)) }
        let document = try Document(data: compile(name).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.delegate = sink
        return (runtime, sink)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func fieldButton(_ id: String, x: Double, y: Double = 0, w: Double = 40, h: Double = 40, iw: Double = 24, ih: Double = 24, state: String = "shown", press: Double = 1, hover: String = "", help: String = "", hold: String = "suppressTap") -> Value {
        .record(LoomRecord([
            "id": .string(id), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h),
            "icon": .string("chatFieldButton:\(id):1"), "hover": .string(hover),
            "iw": .double(iw), "ih": .double(ih), "ix": .double((w - iw) / 2), "iy": .double((h - ih) / 2),
            "state": .string(state), "press": .double(press), "help": .string(help), "hold": .string(hold),
        ]))
    }

    private func fieldRecord(_ buttons: [Value], anim: Bool = false, w: Double = 160) -> Value {
        .record(LoomRecord([
            "w": .double(w), "h": .double(40), "anim": .bool(anim),
            "move": .record(LoomRecord(["duration": .double(0)])),
            "buttons": .list(buttons),
        ]))
    }

    func testDocumentsAreSelfContained() throws {
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let roles: [String: [LoomLibrary]] = [
            "iconbutton": [LoomTelegramLibraries.chatInputAttach, LoomTelegramLibraries.chatInputAI, LoomTelegramLibraries.chatInputExpand],
            "botmenu": [LoomTelegramLibraries.chatInputBotMenu],
            "fieldbuttons": [LoomTelegramLibraries.chatInputActions],
        ]
        for name in ["iconbutton", "botmenu", "fieldbuttons"] {
            let document = try compile(name)
            let allowed = Set((roles[name] ?? []).flatMap { $0.functions.map(\.name) })
            XCTAssertTrue(document.functions.allSatisfy { allowed.contains($0) || $0.hasPrefix("ui.") }, "\(name): only its role library")
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(name): no appear handler")
            XCTAssertTrue(document.handlers.contains { $0.name == "update" }, "\(name): update handler")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(name): embedded metadata only")
            XCTAssertEqual(document.meta["acceptsFocus"]?.isTruthy, false, "\(name): never takes focus from the text view")
        }
    }

    func testFieldButtonsKeepNativeFramesAndCentreIcons() throws {
        let (runtime, _) = try runtime("fieldbuttons")
        _ = runtime.handle("update", [fieldRecord([
            fieldButton("entertainments", x: 120, hover: "chatFieldButton:entertainments.hover:1"),
            fieldButton("keyboard", x: 80, y: 7, h: 26, iw: 22, ih: 20),
            fieldButton("gift", x: 40, iw: 21, ih: 21, press: 1.03),
        ])])
        layout(runtime, size: CGSize(width: 160, height: 40))

        for (id, x, y, w, h) in [("entertainments", 120.0, 0.0, 40.0, 40.0), ("keyboard", 80, 7, 40, 26), ("gift", 40, 0, 40, 40)] {
            let slot = try XCTUnwrap(element("slot." + id, in: runtime.root), id)
            XCTAssertEqual(frameInRoot(slot), CGRect(x: x, y: y, width: w, height: h), "\(id): \(legacyBehaviors[0])")
        }
        let keyboardIcon = try XCTUnwrap(element("icon.keyboard", in: runtime.root))
        XCTAssertEqual(frameInRoot(keyboardIcon), CGRect(x: 89, y: 10, width: 22, height: 20), legacyBehaviors[0])
        let giftIcon = try XCTUnwrap(element("icon.gift", in: runtime.root))
        XCTAssertEqual(frameInRoot(giftIcon), CGRect(x: 49.5, y: 9.5, width: 21, height: 21), legacyBehaviors[0])

        XCTAssertEqual(element("icon.entertainments", in: runtime.root)?.style.hoverImage, "chatFieldButton:entertainments.hover:1", legacyBehaviors[3])
        XCTAssertEqual(element("icon.gift", in: runtime.root)?.style.hoverImage, "", legacyBehaviors[3])
        XCTAssertEqual(element("tap.gift", in: runtime.root)?.style.scale, 1)
        XCTAssertNotNil(element("tap.gift", in: runtime.root)?.style.onTap, legacyBehaviors[2])
        XCTAssertNil(element("slot.mute", in: runtime.root), "a button outside the view is absent")
    }

    func testFieldButtonsHideAndRemove() throws {
        let (runtime, _) = try runtime("fieldbuttons")
        _ = runtime.handle("update", [fieldRecord([
            fieldButton("entertainments", x: 120),
            fieldButton("keyboard", x: 80, state: "hidden"),
            fieldButton("scheduled", x: 80, state: "gone"),
        ], anim: true)])
        layout(runtime, size: CGSize(width: 160, height: 40))

        XCTAssertEqual(element("fade.entertainments", in: runtime.root)?.style.opacity, 1)
        XCTAssertEqual(element("spring.entertainments", in: runtime.root)?.style.scale, 1)
        XCTAssertEqual(element("fade.keyboard", in: runtime.root)?.style.opacity, 0, legacyBehaviors[1])
        XCTAssertEqual(element("spring.keyboard", in: runtime.root)?.style.scale, 0.2, legacyBehaviors[1])
        XCTAssertEqual(element("gone.keyboard", in: runtime.root)?.style.scale, 1, legacyBehaviors[1])
        XCTAssertEqual(element("fade.scheduled", in: runtime.root)?.style.opacity, 0, legacyBehaviors[1])
        XCTAssertEqual(element("gone.scheduled", in: runtime.root)?.style.scale, 0.01, legacyBehaviors[1])
        XCTAssertEqual(element("spring.scheduled", in: runtime.root)?.style.scale, 1, legacyBehaviors[1])

        _ = runtime.handle("update", [fieldRecord([fieldButton("entertainments", x: 120)])])
        layout(runtime, size: CGSize(width: 160, height: 40))
        XCTAssertNil(element("slot.scheduled", in: runtime.root), legacyBehaviors[1])
        XCTAssertNil(element("slot.keyboard", in: runtime.root), legacyBehaviors[1])
    }

    func testFieldButtonEventsCarryTheButtonId() throws {
        let (runtime, sink) = try runtime("fieldbuttons")
        _ = runtime.handle("update", [fieldRecord([
            fieldButton("entertainments", x: 120),
            fieldButton("secretTimer", x: 80, help: "Timer", hold: "menu"),
        ])])
        layout(runtime, size: CGSize(width: 160, height: 40))

        let timer = try XCTUnwrap(element("tap.secretTimer", in: runtime.root))
        XCTAssertEqual(timer.style.tooltip, "Timer")
        runtime.perform(action: try XCTUnwrap(timer.style.onTap), on: timer)
        runtime.perform(action: try XCTUnwrap(timer.style.onLongPress), on: timer)
        runtime.perform(action: try XCTUnwrap(timer.style.onMenu), on: timer)
        let emoji = try XCTUnwrap(element("tap.entertainments", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(emoji.style.onTap), on: emoji)

        XCTAssertEqual(sink.events.map(\.name), ["chatInputActions.tap", "chatInputActions.long", "chatInputActions.menu", "chatInputActions.tap"], legacyBehaviors[4])
        XCTAssertEqual(sink.events.map { $0.args.first?.asString }, ["secretTimer", "secretTimer", "secretTimer", "entertainments"], legacyBehaviors[4])
    }

    func testFieldButtonsHideFromVoiceOver() throws {
        let (runtime, _) = try runtime("fieldbuttons")
        _ = runtime.handle("update", [fieldRecord([fieldButton("gift", x: 40)])])
        layout(runtime, size: CGSize(width: 160, height: 40))
        XCTAssertEqual(element("fieldbuttons", in: runtime.root)?.style.accessibilityRole, "none", "the native buttons stay the VoiceOver elements")
    }

    private func iconRecord(tap: Bool) -> Value {
        .record(LoomRecord([
            "icon": .string("chatInputButton:icon:1"), "iw": .double(24), "ih": .double(22),
            "tap": .bool(tap), "press": .double(tap ? 1.03 : 1),
        ]))
    }

    func testIconButtonSlotCentresAndOnlyTappableSlotsTap() throws {
        let (attach, _) = try runtime("iconbutton")
        _ = attach.handle("update", [iconRecord(tap: false)])
        layout(attach, size: CGSize(width: 40, height: 40))
        let attachIcon = try XCTUnwrap(element("icon", in: attach.root))
        XCTAssertEqual(frameInRoot(attachIcon), CGRect(x: 8, y: 9, width: 24, height: 22), legacyBehaviors[5])
        XCTAssertNil(element("button", in: attach.root), legacyBehaviors[5])
        var taps = 0
        attach.root.forEachDescendant { if $0.style.onTap != nil { taps += 1 } }
        XCTAssertEqual(taps, 0, legacyBehaviors[5])

        let (ai, sink) = try runtime("iconbutton")
        _ = ai.handle("update", [iconRecord(tap: true)])
        layout(ai, size: CGSize(width: 40, height: 40))
        let aiIcon = try XCTUnwrap(element("icon", in: ai.root))
        XCTAssertEqual(frameInRoot(aiIcon), CGRect(x: 8, y: 9, width: 24, height: 22), legacyBehaviors[5])
        let button = try XCTUnwrap(element("button", in: ai.root))
        XCTAssertEqual(button.style.pressScale, 1.03, legacyBehaviors[2])
        ai.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        ai.perform(action: try XCTUnwrap(button.style.onLongPress), on: button)
        XCTAssertEqual(sink.events.map(\.name), ["chatInputAttach.tap", "chatInputAttach.long"], legacyBehaviors[4])
        XCTAssertEqual(element("slot", in: ai.root)?.style.accessibilityRole, "none")
    }

    private func botRecord(title: String, width: Double) -> Value {
        .record(LoomRecord([
            "w": .double(width), "h": .double(40),
            "fx": .double(3), "fy": .double(3), "fw": .double(width - 6), "fh": .double(34),
            "fill": .string("#3390ecff"), "title": .string(title), "fg": .string("#ffffffff"),
            "tx": .double(38), "ty": .double(12),
            "motion": .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")])),
        ]))
    }

    func testBotMenuFillAndTitle() throws {
        let (runtime, _) = try runtime("botmenu")
        _ = runtime.handle("update", [botRecord(title: "", width: 40)])
        layout(runtime, size: CGSize(width: 40, height: 40))
        let fill = try XCTUnwrap(element("fill", in: runtime.root))
        XCTAssertEqual(frameInRoot(fill), CGRect(x: 3, y: 3, width: 34, height: 34), legacyBehaviors[6])
        XCTAssertEqual(fill.style.cornerRadius, 17, legacyBehaviors[6])
        XCTAssertNil(element("title", in: runtime.root), legacyBehaviors[6])

        _ = runtime.handle("update", [botRecord(title: "Open App", width: 120)])
        layout(runtime, size: CGSize(width: 120, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("fill", in: runtime.root))), CGRect(x: 3, y: 3, width: 114, height: 34), legacyBehaviors[6])
        let title = try XCTUnwrap(element("title", in: runtime.root))
        XCTAssertEqual(frameInRoot(title).origin, CGPoint(x: 38, y: 12), legacyBehaviors[6])
        var taps = 0
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps += 1 } }
        XCTAssertEqual(taps, 0, "the native glass control keeps the bot menu's clicks")
    }
}
