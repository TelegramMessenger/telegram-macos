import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSelectionFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "MessageActionsPanelView: the delete button is a 40 x 40 pill 12 pt from the leading edge at the top, the forward button a 40 x 40 pill 12 pt from the trailing edge, each icon centred at its backing size, unrounded",
        "The count pill is the measured title plus 10 pt on each side, centred in the panel (unrounded) and as tall as the panel minus the 12 pt input bottom inset; the title is centred in it with rounded offsets",
        "The count title is 14 pt medium, one line, truncated in the middle, grayText (or the surface secondary) with nothing selected or nothing allowed, text (or the surface foreground) otherwise",
        "Delete is disabled and dimmed to 0.3 when it is not allowed",
        "Forward is dimmed to 0.3 when it is not allowed but stays tappable with a selection so it can show the restriction toast; with nothing selected it is disabled",
        "A click on delete runs deleteSelectedMessages and a click on forward runs forwardSelectedMessages (or the restriction toast); the panel's buttons scale to 1.03 while pressed and never dim",
        "Delete and Forward are VoiceOver buttons with the legacy labels",
        "While the delete modal morphs out of the delete pill, the delete icon is hidden and returns when the morph releases it",
        "Layout changes follow the caller's transition; immediate updates snap",
    ]

    private let hostOnlyBehaviors = [
        "The three glass pills stay native LiquidGlassViews in one glass container (the chat input glass morph reads their frames); the glass lane adopts merged Loom glass later",
        "The delete modal's morph source is a native, hit-test transparent anchor at the delete frame that carries the delete glass ghost",
        "The pressed glass stretch of the native ghosts (GlassTouchEffect) is not driven by the Loom press",
    ]

    private struct Fixture {
        var width: CGFloat = 400
        var height: CGFloat = 52
        var text = "2 messages selected"
        var textSize = CGSize(width: 141, height: 17)
        var canDelete = true
        var canForward = true
        var forwardEnabled = true
        var motion: Value = .record(LoomRecord(["duration": .double(0)]))
        var color = "#000000ff"
    }

    private func button(x: CGFloat, alpha: Double, enabled: Bool, icon: String, label: String) -> Value {
        .record(LoomRecord([
            "x": .double(Double(x)), "y": .double(0), "w": .double(40), "h": .double(40),
            "icon": .string(icon), "iconX": .double(9.5), "iconY": .double(8), "iconW": .double(21), "iconH": .double(24),
            "alpha": .double(alpha), "enabled": .bool(enabled), "label": .string(label),
        ]))
    }

    private func countFrame(_ f: Fixture) -> CGRect {
        let w = f.textSize.width + 20
        return CGRect(x: (f.width - w) / 2, y: 0, width: w, height: f.height - 12)
    }

    private func textFrame(_ f: Fixture) -> CGRect {
        let c = countFrame(f)
        return CGRect(x: (c.width - f.textSize.width) / 2, y: ((c.height - f.textSize.height) / 2).rounded(), width: f.textSize.width, height: f.textSize.height)
    }

    private func record(_ f: Fixture) -> Value {
        let c = countFrame(f)
        let t = textFrame(f)
        return .record(LoomRecord([
            "w": .double(Double(f.width)), "h": .double(Double(f.height)),
            "motion": f.motion,
            "delete": button(x: 12, alpha: f.canDelete ? 1 : 0.3, enabled: f.canDelete, icon: "chatSelection:delete:1", label: "Delete"),
            "forward": button(x: f.width - 52, alpha: f.canForward ? 1 : 0.3, enabled: f.forwardEnabled, icon: "chatSelection:forward:1", label: "Forward"),
            "count": .record(LoomRecord([
                "x": .double(Double(c.minX)), "y": .double(0), "w": .double(Double(c.width)), "h": .double(Double(c.height)),
                "text": .string(f.text), "color": .string(f.color),
                "textX": .double(Double(t.minX)), "textY": .double(Double(t.minY)), "textW": .double(Double(t.width)), "textH": .double(Double(t.height)),
            ])),
        ]))
    }

    private func apply(_ f: Fixture) throws -> SelectionFlow {
        let flow = try SelectionFlow()
        flow.update(record(f), size: CGSize(width: f.width, height: f.height))
        return flow
    }

    func testOneSelectedLaysOutDeleteCountAndForward() throws {
        let f = Fixture(text: "1 message selected", textSize: CGSize(width: 128, height: 17))
        let flow = try apply(f)
        let delete = try XCTUnwrap(flow.element("delete"))
        let forward = try XCTUnwrap(flow.element("forward"))
        let count = try XCTUnwrap(flow.element("count"))
        let text = try XCTUnwrap(flow.element("countText"))
        XCTAssertEqual(flow.frameInRoot(delete), CGRect(x: 12, y: 0, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(forward), CGRect(x: 348, y: 0, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(count), countFrame(f), legacyBehaviors[1])
        let t = textFrame(f)
        XCTAssertEqual(flow.frameInRoot(text), t.offsetBy(dx: countFrame(f).minX, dy: 0), legacyBehaviors[1])
        XCTAssertEqual(text.style.text, "1 message selected", legacyBehaviors[2])
        let icon = try XCTUnwrap(flow.elements.first { $0.kind == .image && $0.style.image == "chatSelection:delete:1" })
        XCTAssertEqual(flow.frameInRoot(icon), CGRect(x: 21.5, y: 8, width: 21, height: 24), legacyBehaviors[0])
        XCTAssertEqual(delete.style.pressScale, 1.03, legacyBehaviors[5])
        XCTAssertEqual(delete.style.accessibilityLabel, "Delete", legacyBehaviors[6])
        XCTAssertEqual(delete.style.accessibilityRole, "button", legacyBehaviors[6])
        XCTAssertEqual(forward.style.accessibilityLabel, "Forward", legacyBehaviors[6])
    }

    func testManySelectedWidensTheCountPill() throws {
        let one = Fixture(text: "1 message selected", textSize: CGSize(width: 128, height: 17))
        let many = Fixture(text: "12 messages selected", textSize: CGSize(width: 148, height: 17))
        let flow = try apply(one)
        flow.update(record(many), size: CGSize(width: many.width, height: many.height))
        let count = try XCTUnwrap(flow.element("count"))
        XCTAssertEqual(flow.frameInRoot(count), countFrame(many), legacyBehaviors[1])
        XCTAssertEqual(flow.element("countText")?.style.text, "12 messages selected", legacyBehaviors[1])
    }

    func testDisallowedActionsDimAndDisable() throws {
        var f = Fixture()
        f.canDelete = false
        f.canForward = false
        f.forwardEnabled = true
        f.color = "#8e8e93ff"
        let flow = try apply(f)
        let delete = try XCTUnwrap(flow.element("delete"))
        let forward = try XCTUnwrap(flow.element("forward"))
        XCTAssertEqual(delete.style.opacity, 0.3, legacyBehaviors[3])
        XCTAssertTrue(delete.style.disabled, legacyBehaviors[3])
        XCTAssertEqual(forward.style.opacity, 0.3, legacyBehaviors[4])
        XCTAssertFalse(forward.style.disabled, legacyBehaviors[4])

        f.forwardEnabled = false
        flow.update(record(f), size: CGSize(width: f.width, height: f.height))
        XCTAssertTrue(try XCTUnwrap(flow.element("forward")).style.disabled, legacyBehaviors[4])
    }

    func testTapsCallTheButtonId() throws {
        let flow = try apply(Fixture())
        try flow.tap("delete")
        try flow.tap("forward")
        XCTAssertEqual(flow.events.map(\.0), ["chatInputSelection.tap", "chatInputSelection.tap"], legacyBehaviors[5])
        XCTAssertEqual(flow.events.map { $0.1.first }, [.string("delete"), .string("forward")], legacyBehaviors[5])
        XCTAssertNil(try XCTUnwrap(flow.element("count")).style.onTap, legacyBehaviors[5])
    }

    func testHoldHidesTheDeleteIconOnly() throws {
        let flow = try apply(Fixture())
        XCTAssertTrue(flow.runtime.handle("hold", [.bool(true)]))
        flow.layout(size: CGSize(width: 400, height: 52))
        XCTAssertEqual(try XCTUnwrap(flow.element("delete")).style.opacity, 0, legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(flow.element("forward")).style.opacity, 1, legacyBehaviors[7])
        XCTAssertTrue(flow.runtime.handle("hold", [.bool(false)]))
        flow.layout(size: CGSize(width: 400, height: 52))
        XCTAssertEqual(try XCTUnwrap(flow.element("delete")).style.opacity, 1, legacyBehaviors[7])
    }

    func testMotionFollowsTheTransition() throws {
        var f = Fixture()
        let flow = try apply(f)
        XCTAssertEqual(try XCTUnwrap(flow.element("count")).style.animation, 0, legacyBehaviors[8])
        f.motion = .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")]))
        f.width = 500
        flow.update(record(f), size: CGSize(width: f.width, height: f.height))
        XCTAssertEqual(try XCTUnwrap(flow.element("count")).style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[8])
        XCTAssertEqual(try XCTUnwrap(flow.element("forward")).style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[8])
        XCTAssertEqual(flow.frameInRoot(try XCTUnwrap(flow.element("forward"))).minX, 448, legacyBehaviors[8])
    }

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.selection.loom")
        let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        var documents = [(sourceURL.lastPathComponent, try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules))]
        documents.append((bundledURL.lastPathComponent, try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))))
        for (file, document) in documents {
            XCTAssertEqual(document.functions, ["chatInputSelection.tap"], "\(file): uses only chatInputSelection")
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(file): no appear handler")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(file): only embedded screen metadata")
            XCTAssertEqual(document.meta["acceptsFocus"], .bool(false), "\(file): never takes focus from the native text view")
        }
    }
}

private final class SelectionFlow: LoomRuntimeDelegate {
    let runtime: LoomRuntime
    private let engine = LayoutEngine(measurer: FixedMeasurer())
    private let log = ChatInputCallLog()
    var events: [(String, [Value])] { log.calls }

    init() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.selection.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = log.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.delegate = self
        engine.scale = 2
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {}

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    func update(_ record: Value, size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(runtime.handle("update", [record]), file: file, line: line)
        layout(size: size)
    }

    func layout(size: CGSize) {
        _ = runtime.flush()
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    var elements: [Element] {
        all(runtime.root)
    }

    func element(_ id: String) -> Element? {
        elements.first { $0.style.id == id }
    }

    func tap(_ id: String) throws {
        let element = try XCTUnwrap(self.element(id))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func all(_ root: Element) -> [Element] {
        [root] + root.children.flatMap { all($0) }
    }
}
