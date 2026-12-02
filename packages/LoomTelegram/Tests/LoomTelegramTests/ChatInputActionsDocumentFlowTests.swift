import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputActionsDocumentFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "With the document switch on no ChatInputActionsView, ChatInputAttachButton, ChatInputMenuView or ChatInputSendAsView exists: each button is a VoiceOver button of the chat.input document with the legacy label",
        "The AI button fades in over 0.2 s and leaves like performSubviewRemoval(scale: true); while it is gone it draws nothing and takes no clicks",
        "A morph that holds the attach button (preview sender, attach menu items) hides its icon until the modal releases it",
        "Hovering the entertainments button reports the button id and whether the pointer entered or left (LongOver opens the emoji panel after 0.3 s)",
        "The bot menu draws its Lottie icon as the hosted botmenu:lottie Media at the animation view's frame (5, 5, 30, 30)",
        "The bot menu and send-as parts draw nothing while they are gone and keep their row for the exit animation",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func directory() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
    }

    private func compile(_ name: String) throws -> Document {
        let directory = self.directory()
        let source = try String(contentsOf: directory.appendingPathComponent(name + ".loom"), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: { path, _ in
            LoomModuleSource(id: path, text: try String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8))
        })
        return try Document(data: document.encoded())
    }

    private func runtime() throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let runtime = LoomRuntime(document: try compile("chat.input"), libraries: chatInputCallRegistry { [weak sink] name, args in sink?.emitted.append((name, args)) }, trust: .app)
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

    private func frames(_ runtime: LoomRuntime) -> [String: CGRect] {
        var result: [String: CGRect] = [:]
        func collect(_ element: Element, origin: CGPoint) {
            let transparent = element.kind.isTransparent
            let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if !transparent, !element.style.id.isEmpty, result[element.style.id] == nil { result[element.style.id] = frame }
            for child in element.children { collect(child, origin: transparent ? origin : frame.origin) }
        }
        collect(runtime.root, origin: .zero)
        return result
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func initialState(_ name: String) throws -> [String: Value] {
        var fields: [String: Value] = [:]
        for slot in try compile(name).state { fields[slot.name] = slot.initial }
        return fields
    }

    private func row(key: String, kind: String, frame: CGRect, state: [String: Value]) -> Value {
        .record(LoomRecord([
            "key": .string(key), "kind": .string(kind),
            "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height),
            "d": .double(0), "c": .string("easeOut"), "o": .double(1), "od": .double(0), "oc": .string("easeOut"),
            "cl": .bool(false), "cx": .double(frame.minX), "cy": .double(frame.minY), "cw": .double(frame.width), "ch": .double(frame.height), "cr": .double(0),
            "st": .record(LoomRecord(state)),
        ]))
    }

    private func open(_ runtime: LoomRuntime, rows: [Value]) {
        let size = CGSize(width: 600, height: 120)
        XCTAssertTrue(runtime.handle("document", [.record(LoomRecord(["on": .bool(true), "w": .double(size.width), "h": .double(size.height)]))]))
        XCTAssertTrue(runtime.handle("parts", [.list(rows)]))
        layout(runtime, size: size)
    }

    private func icon(off: Bool, held: Bool = false) -> Value {
        .record(LoomRecord([
            "icon": .string("chatInputButton.1:icon:1"), "iw": .double(24), "ih": .double(24), "tap": .bool(true), "press": .double(1),
            "label": .string("Attach Media"), "held": .bool(held), "off": .bool(off), "anim": .bool(false),
        ]))
    }

    func testIconButtonIsALabelledButtonAndDrawsNothingWhileOff() throws {
        let (runtime, sink) = try runtime()
        var state = try initialState("chat.input.iconbutton")
        state["s"] = icon(off: false)
        open(runtime, rows: [row(key: "a", kind: "iconbutton", frame: CGRect(x: 12, y: 68, width: 40, height: 40), state: state)])
        let button = try XCTUnwrap(element("a.button", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(button.style.accessibilityRole, "button", legacyBehaviors[0])
        XCTAssertEqual(button.style.accessibilityLabel, "Attach Media", legacyBehaviors[0])
        XCTAssertEqual(frames(runtime)["a.icon"], CGRect(x: 20, y: 76, width: 24, height: 24), legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputAttach.tap", legacyBehaviors[0])
        XCTAssertEqual(sink.emitted.last?.1, [], legacyBehaviors[0])

        state["s"] = icon(off: true)
        XCTAssertTrue(runtime.handle("parts", [.list([row(key: "a", kind: "iconbutton", frame: CGRect(x: 12, y: 68, width: 40, height: 40), state: state)])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        XCTAssertNil(element("a.button", in: runtime.root), legacyBehaviors[1])
        XCTAssertNotNil(element("a.box", in: runtime.root), legacyBehaviors[1])
    }

    func testHeldIconIsTransparent() throws {
        let (runtime, _) = try runtime()
        var state = try initialState("chat.input.iconbutton")
        state["s"] = icon(off: false, held: true)
        open(runtime, rows: [row(key: "a", kind: "iconbutton", frame: CGRect(x: 12, y: 68, width: 40, height: 40), state: state)])
        XCTAssertEqual(element("a.icon", in: runtime.root)?.style.opacity, 0, legacyBehaviors[2])
    }

    func testFieldButtonsAreLabelledAndReportHover() throws {
        let (runtime, sink) = try runtime()
        var state = try initialState("chat.input.fieldbuttons")
        func button(_ id: String, x: Double, state: String, hov: Bool, label: String) -> Value {
            .record(LoomRecord([
                "id": .string(id), "x": .double(x), "y": .double(0), "w": .double(40), "h": .double(40),
                "icon": .string("chatFieldButton.1:\(id):1"), "hover": .string(""),
                "iw": .double(24), "ih": .double(24), "ix": .double(8), "iy": .double(8),
                "state": .string(state), "press": .double(1), "help": .string(""), "label": .string(label), "hov": .bool(hov),
            ]))
        }
        state["s"] = .record(LoomRecord([
            "w": .double(160), "h": .double(40), "anim": .bool(false), "move": .record(LoomRecord(["duration": .double(0)])),
            "buttons": .list([
                button("entertainments", x: 120, state: "shown", hov: true, label: "Stickers"),
                button("gift", x: 80, state: "hidden", hov: false, label: "Gift"),
                button("keyboard", x: 40, state: "gone", hov: false, label: "Bot Keyboard"),
            ]),
        ]))
        open(runtime, rows: [row(key: "f", kind: "fieldbuttons", frame: CGRect(x: 100, y: 70, width: 160, height: 40), state: state)])
        let entertainments = try XCTUnwrap(element("f.tap.entertainments", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(entertainments.style.accessibilityRole, "button", legacyBehaviors[0])
        XCTAssertEqual(entertainments.style.accessibilityLabel, "Stickers", legacyBehaviors[0])
        let hover = try XCTUnwrap(entertainments.style.onHover, legacyBehaviors[3])
        for hovering in [true, false] {
            runtime.perform(action: hover, on: entertainments, arguments: [.bool(hovering)])
            XCTAssertEqual(sink.emitted.last?.0, "chatInputActions.hover", legacyBehaviors[3])
            XCTAssertEqual(sink.emitted.last?.1, [.string("entertainments"), .bool(hovering)], legacyBehaviors[3])
        }
        for (id, label) in [("gift", "Gift"), ("keyboard", "Bot Keyboard")] {
            let inactive = try XCTUnwrap(element("f.tap." + id, in: runtime.root))
            XCTAssertEqual(inactive.style.accessibilityRole, "none", legacyBehaviors[0])
            XCTAssertEqual(inactive.style.accessibilityLabel, label, legacyBehaviors[0])
            XCTAssertNil(inactive.style.onTap)
            XCTAssertNil(inactive.style.onHover)
            XCTAssertNil(inactive.style.onMenu)
            XCTAssertNil(inactive.style.onLongPress)
        }
        XCTAssertEqual(element("f.fieldbuttons", in: runtime.root)?.style.accessibilityRole, "", legacyBehaviors[0])
    }

    func testBotMenuHostsTheLottieAndHidesWhileOff() throws {
        let (runtime, _) = try runtime()
        var state = try initialState("chat.input.botmenu")
        func bot(off: Bool) -> Value {
            .record(LoomRecord([
                "w": .double(40), "h": .double(40), "fx": .double(3), "fy": .double(3), "fw": .double(34), "fh": .double(34),
                "fill": .string("accent"), "title": .string(""), "fg": .string("white"), "tx": .double(38), "ty": .double(0),
                "motion": .record(LoomRecord(["duration": .double(0)])),
                "lottie": .bool(true), "ax": .double(5), "ay": .double(5), "aw": .double(30), "ah": .double(30),
                "label": .string("Menu"), "off": .bool(off), "anim": .bool(false),
            ]))
        }
        state["s"] = bot(off: false)
        open(runtime, rows: [row(key: "b", kind: "botmenu", frame: CGRect(x: 12, y: 68, width: 40, height: 40), state: state)])
        let lottie = try XCTUnwrap(frames(runtime)["b.lottie"], legacyBehaviors[4])
        XCTAssertEqual(lottie, CGRect(x: 17, y: 73, width: 30, height: 30), legacyBehaviors[4])
        XCTAssertEqual(element("b.lottie", in: runtime.root)?.style.image, "botmenu:lottie", legacyBehaviors[4])

        state["s"] = bot(off: true)
        XCTAssertTrue(runtime.handle("parts", [.list([row(key: "b", kind: "botmenu", frame: CGRect(x: 12, y: 68, width: 40, height: 40), state: state)])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        XCTAssertNil(element("b.fill", in: runtime.root), legacyBehaviors[5])
    }

    func testSendAsDrawsNothingWhileOff() throws {
        let (runtime, _) = try runtime()
        var state = try initialState("chat.input.sendas")
        state["s"] = .record(LoomRecord([
            "w": .double(34), "h": .double(34), "d": .double(0.3), "label": .string("Send as"), "off": .bool(true), "anim": .bool(false),
            "items": .list([.record(LoomRecord(["key": .int(1), "avatar": .string("a"), "side": .double(34), "scale": .double(1), "ks": .list([]), "kt": .list([]), "since": .double(0), "x": .double(0), "y": .double(0)]))]),
        ]))
        open(runtime, rows: [row(key: "s", kind: "sendas", frame: CGRect(x: 60, y: 70, width: 34, height: 34), state: state)])
        XCTAssertNil(element("s.avatar.1", in: runtime.root), legacyBehaviors[5])
    }
}
