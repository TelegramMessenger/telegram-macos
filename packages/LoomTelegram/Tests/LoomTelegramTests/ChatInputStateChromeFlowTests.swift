import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputStateChromeFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputStateView in document mode: the 20 pt glass pill is drawn by Loom at the container frame the legacy updateLayout computes (12 pt edges, panel height - 12)",
        "ChatInputActionButtonView: left/right additions are 40x40 glass buttons at inputSideInset from each edge; a click runs the addition with an NSView anchor",
        "A click on the pill runs the state's action (containerView click handler)",
        "ChatInputNewsChannelView: in added modes a click, a right click and a long press open the news context menu",
        "setMorphGlassHidden hides only the glass; the content and the click target stay",
        "Records without chrome render exactly as before (legacy switch-off path)",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func sourceURL(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(name).loom")
    }

    private func runtime(_ name: String) throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let libraries = chatInputCallRegistry { [weak sink] name, args in sink?.emitted.append((name, args)) }
        let source = try String(contentsOf: sourceURL(name), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.delegate = sink
        return (runtime, sink)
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

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func chrome(x: Double, w: Double, interactive: Bool = true, menu: Bool = false, hidden: Bool = false, additions: [Value] = []) -> Value {
        .record(LoomRecord([
            "pw": .double(600), "ph": .double(52), "x": .double(x), "y": .double(0), "w": .double(w), "h": .double(40),
            "tint": .list([.double(1), .double(1), .double(1), .double(0.4)]), "appearance": .string(""),
            "hidden": .bool(hidden), "motion": .record(LoomRecord(["duration": .double(0)])),
            "interactive": .bool(interactive), "press": .bool(true), "menu": .bool(menu),
            "label": .string(""), "role": .string("none"), "tooltip": .string(""), "additions": .list(additions),
        ]))
    }

    private func addition(_ side: String, x: Double) -> Value {
        .record(LoomRecord([
            "id": .string("\(side).channel_gift"), "side": .string(side), "icon": .string("chatInputStateChrome:\(side):1"),
            "iconW": .double(24), "iconH": .double(24), "iconX": .double(8), "iconY": .double(8),
            "x": .double(x), "y": .double(0), "label": .string("Gift"),
        ]))
    }

    private func action(chrome: Value?) -> Value {
        var fields: [String: Value] = [
            "kind": .string("action"), "mode": .string("plain"), "title": .string("Mute"), "key": .int(0),
            "weight": .string("regular"), "color": .string("#000000ff"),
            "accent": .string("#3390ecff"), "accentPressed": .string("#3390eccc"),
            "x": .double(35), "y": .double(11), "tw": .double(70),
            "cx": .double(0), "cw": .double(140), "ch": .double(40),
            "w": .double(140), "h": .double(40),
        ]
        if let chrome { fields["chrome"] = chrome }
        return .record(LoomRecord(fields))
    }

    func testActionPillSitsAtTheLegacyContainerFrame() throws {
        let (runtime, _) = try runtime("chat.input.state")
        XCTAssertTrue(runtime.handle("update", [action(chrome: chrome(x: 230, w: 140))]))
        layout(runtime, size: CGSize(width: 600, height: 52))
        let pill = try XCTUnwrap(element("pill", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(pill), CGRect(x: 230, y: 0, width: 140, height: 40), legacyBehaviors[0])
        let title = try XCTUnwrap(element("title.0", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(title).origin, CGPoint(x: 265, y: 11), legacyBehaviors[0])
    }

    func testAdditionsAreGlassButtonsThatEmitTheirSide() throws {
        let (runtime, sink) = try runtime("chat.input.state")
        let value = action(chrome: chrome(x: 230, w: 140, additions: [addition("left", x: 12), addition("right", x: 548)]))
        XCTAssertTrue(runtime.handle("update", [value]))
        layout(runtime, size: CGSize(width: 600, height: 52))
        let left = try XCTUnwrap(element("addition.left.channel_gift", in: runtime.root), legacyBehaviors[1])
        let right = try XCTUnwrap(element("addition.right.channel_gift", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(left), CGRect(x: 12, y: 0, width: 40, height: 40), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(right), CGRect(x: 548, y: 0, width: 40, height: 40), legacyBehaviors[1])
        runtime.perform(action: try XCTUnwrap(right.style.onTap, legacyBehaviors[1]), on: right)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputState.addition", legacyBehaviors[1])
        XCTAssertEqual(sink.emitted.last?.1, [.string("right")], legacyBehaviors[1])
    }

    func testPillTapRunsTheAction() throws {
        let (runtime, sink) = try runtime("chat.input.state")
        XCTAssertTrue(runtime.handle("update", [action(chrome: chrome(x: 230, w: 140))]))
        layout(runtime, size: CGSize(width: 600, height: 52))
        let pill = try XCTUnwrap(element("pill", in: runtime.root), legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(pill.style.onTap, legacyBehaviors[2]), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputState.action", legacyBehaviors[2])
    }

    func testNewsPillOpensTheMenuInAddedModes() throws {
        let (runtime, sink) = try runtime("chat.input.news")
        let news: Value = .record(LoomRecord([
            "w": .double(220), "h": .double(40), "accent": .string("#3390ecff"), "accentOn": .bool(false),
            "aw": .double(216), "ah": .double(36), "af": .list([]), "afd": .double(0.2), "afs": .double(0),
            "glares": .list([]), "cx": .double(60), "cw": .double(100), "tx": .double(0), "ty": .double(11),
            "tw": .double(80), "th": .double(18), "glyphs": .list([]), "iconGhosts": .list([]), "chevronGhosts": .list([]),
            "icon": .string(""), "chevron": .string(""), "motion": .record(LoomRecord(["duration": .double(0)])),
            "roll": .record(LoomRecord(["duration": .double(0)])), "fd": .double(0.2),
            "chrome": chrome(x: 190, w: 220, menu: true),
        ]))
        XCTAssertTrue(runtime.handle("update", [news]))
        layout(runtime, size: CGSize(width: 600, height: 52))
        let pill = try XCTUnwrap(element("pill", in: runtime.root), legacyBehaviors[3])
        XCTAssertEqual(frameInRoot(pill), CGRect(x: 190, y: 0, width: 220, height: 40), legacyBehaviors[3])
        runtime.perform(action: try XCTUnwrap(pill.style.onTap, legacyBehaviors[3]), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputState.menu", legacyBehaviors[3])
        runtime.perform(action: try XCTUnwrap(pill.style.onMenu, legacyBehaviors[3]), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputState.menu", legacyBehaviors[3])
    }

    func testHiddenGlassKeepsContentAndTapTarget() throws {
        let (runtime, sink) = try runtime("chat.input.state")
        XCTAssertTrue(runtime.handle("update", [action(chrome: chrome(x: 230, w: 140, hidden: true))]))
        layout(runtime, size: CGSize(width: 600, height: 52))
        let pill = try XCTUnwrap(element("pill", in: runtime.root), legacyBehaviors[4])
        XCTAssertNotNil(element("title.0", in: runtime.root), legacyBehaviors[4])
        runtime.perform(action: try XCTUnwrap(pill.style.onTap, legacyBehaviors[4]), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "chatInputState.action", legacyBehaviors[4])
    }

    func testRecordsWithoutChromeHaveNoPill() throws {
        let (runtime, _) = try runtime("chat.input.state")
        XCTAssertTrue(runtime.handle("update", [action(chrome: nil)]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        XCTAssertNil(element("pill", in: runtime.root), legacyBehaviors[5])
        XCTAssertNotNil(element("title.0", in: runtime.root), legacyBehaviors[5])
    }
}
