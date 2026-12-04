import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatInputIconFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Stop shows the 14 × 14 stop image at backing size, centered at (13, 13) in a 40 × 40 button",
        "Inline Cancel shows the themed dismiss image at backing size in a button sized to that image",
        "A theme change replaces the image without changing the button's geometry",
        "The button image is decorative, with a clear background and no focus or gesture handlers of its own",
    ]

    private let hostOnlyBehaviors = [
        "The stop bitmap is a square in the theme text color with 3 pt corners, and Inline Cancel uses chatInlineDismiss tinted darkGrayText",
        "The native image fades in over 0.2 s on first assignment and animates contents over 0.2 s on replacement",
        "The parent selects which action is visible, prefers Stop over inline loading, and otherwise gives the loader priority over Inline Cancel. It owns the glass, press scaling, 0.08 s field fade, and the non-field 0.1 s entrance fade, 0.6 s scale spring and 0.2 s exit fade",
        "The native buttons expose Stop and Cancel to VoiceOver. Stop click stops the custom conversation's answer or the typing draft for the current peer and thread. Inline Cancel on mouse-up clears input for an empty inline query and clears the query for a nonempty one",
    ]

    private func record(image: String, button: CGSize, icon: CGSize) -> Value {
        .record(LoomRecord([
            "icon": .string(image),
            "x": .double(Double((button.width - icon.width) / 2)),
            "y": .double(Double((button.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)), "iconH": .double(Double(icon.height)),
            "w": .double(Double(button.width)), "h": .double(Double(button.height)),
        ]))
    }

    func testStopUsesCenteredBackingSizeAndReplacesItsThemeImage() throws {
        let flow = try ChatInputDrawingFlow("icon")
        let button = CGSize(width: 40, height: 40)
        let backing = CGSize(width: 14, height: 14)
        for (image, behavior) in [("chatIcon:101", legacyBehaviors[0]), ("chatIcon:102", legacyBehaviors[2])] {
            let update = record(image: image, button: button, icon: backing)
            flow.update(update, size: button)
            XCTAssertEqual(flow.runtime.value(of: "s"), update, behavior)
            let icon = try XCTUnwrap(flow.element("icon"))
            XCTAssertEqual(icon.kind, .image, behavior)
            XCTAssertEqual(icon.style.image, image, behavior)
            XCTAssertEqual(flow.frameInRoot(icon), CGRect(x: 13, y: 13, width: 14, height: 14), behavior)
            XCTAssertEqual(flow.root.style.width, 40, behavior)
            XCTAssertEqual(flow.root.style.height, 40, behavior)
        }
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[3])
        flow.assertDrawingOnly(legacyBehaviors[3])
    }

    func testInlineCancelUsesItsImageSizedButton() throws {
        let flow = try ChatInputDrawingFlow("icon")
        let backing = CGSize(width: 16, height: 16)
        for (image, behavior) in [("chatIcon:201", legacyBehaviors[1]), ("chatIcon:202", legacyBehaviors[2])] {
            let update = record(image: image, button: backing, icon: backing)
            flow.update(update, size: backing)
            XCTAssertEqual(flow.runtime.value(of: "s"), update, behavior)
            let icon = try XCTUnwrap(flow.element("icon"))
            XCTAssertEqual(icon.kind, .image, behavior)
            XCTAssertEqual(icon.style.image, image, behavior)
            XCTAssertEqual(flow.frameInRoot(icon), CGRect(origin: .zero, size: backing), behavior)
            XCTAssertEqual(flow.root.style.width, 16, behavior)
            XCTAssertEqual(flow.root.style.height, 16, behavior)
        }
        flow.assertDrawingOnly(legacyBehaviors[3])
    }
}

final class ChatInputDrawingFlow: LoomRuntimeDelegate {
    let runtime: LoomRuntime
    private let engine = LayoutEngine(measurer: FixedMeasurer())
    private var events: [(String, [Value])] = []

    init(_ name: String) throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.\(name).loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.delegate = self
        engine.scale = 2
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        events.append((name, args))
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

    func update(_ record: Value, size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(runtime.handle("update", [record]), file: file, line: line)
        layout(size: size)
    }

    func layout(size: CGSize) {
        _ = runtime.flush()
        engine.layout(runtime.root, in: size)
    }

    var root: Element {
        var element: Element = runtime.root
        while element.kind.isTransparent, element.children.count == 1 { element = element.children[0] }
        return element
    }

    func element(_ id: String) -> Element? {
        elements(in: runtime.root).first { $0.style.id == id }
    }

    func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func assertDrawingOnly(_ behavior: String, functions: Set<String> = [], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.document.meta["background"], .string("clear"), behavior, file: file, line: line)
        XCTAssertEqual(runtime.document.meta["acceptsFocus"], .bool(false), behavior, file: file, line: line)
        XCTAssertTrue(functions.isSuperset(of: runtime.document.functions), behavior, file: file, line: line)
        XCTAssertTrue(runtime.document.sources.isEmpty, behavior, file: file, line: line)
        XCTAssertTrue(events.isEmpty, behavior, file: file, line: line)
        for element in elements(in: runtime.root) {
            let style = element.style
            XCTAssertNil(style.onTap, behavior, file: file, line: line)
            XCTAssertNil(style.onDoubleTap, behavior, file: file, line: line)
            XCTAssertNil(style.onLongPress, behavior, file: file, line: line)
            XCTAssertNil(style.onMenu, behavior, file: file, line: line)
            XCTAssertNil(style.onDrag, behavior, file: file, line: line)
            XCTAssertNil(style.onScrub, behavior, file: file, line: line)
            XCTAssertNil(style.onAccessibilityAction, behavior, file: file, line: line)
            XCTAssertTrue(style.accessibilityLabel.isEmpty, behavior, file: file, line: line)
        }
    }

    private func elements(in root: Element) -> [Element] {
        [root] + root.children.flatMap { elements(in: $0) }
    }
}
