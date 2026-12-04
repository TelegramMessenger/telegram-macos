import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputChipsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputChipsView.layout: the 32 pt attach button sits 2 pt in and vertically centred in the 38 pt row; chips follow 4 pt after it and 6 pt apart, 28 pt tall and centred",
        "ChipView: 12 pt side padding, an optional 12 pt symbol 6 pt before a one-line medium 13 pt title truncated at 180 pt, 14 pt corners, 1.03 press scale, background alpha 0.12 and 0.2 on hover",
        "Click on a toggle chip runs its toggle; click on a menu chip shows its menu (accessibilityPerformShowMenu); right click and long press show the menu of menu chips only",
        "The attach button shows its menu on click, right click and long press (an ImageButton with only a contextMenu)",
        "A picked menu item runs its ContextMenuItem handler",
        "VoiceOver: toggle chips read as check boxes, menu chips and the attach button as buttons",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.chips.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["chatChips.toggle", "chatChips.pick", "ui.menu"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        libraries.implement("chatChips.menu") { args in .list([.record(LoomRecord(["title": .string("menu \(args.first?.asInt ?? -1)"), "id": .int(0)]))]) }
        libraries.implement("chatChips.attachMenu") { _ in .list([.record(LoomRecord(["title": .string("attach"), "id": .int(0)]))]) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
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

    private func chip(_ id: String, _ title: String, toggle: Bool, icon: Bool) -> Value {
        .record(LoomRecord([
            "id": .string(id), "title": .string(title), "fg": .string("#000000ff"), "bg": .string("#8e8e931f"), "hover": .string("#8e8e9333"),
            "icon": .string(icon ? "chatChips:sym:x" : ""), "iconW": .double(icon ? 12 : 0), "iconH": .double(icon ? 12 : 0), "iconY": .double(8), "textY": .double(6), "toggle": .bool(toggle),
        ]))
    }

    private func update(_ runtime: LoomRuntime, chips: [Value]) {
        let value: Value = .record(LoomRecord(["attach": .string("chatChips:attach:1"), "attachW": .double(20), "attachH": .double(20), "attachX": .double(6), "attachY": .double(6), "attachLabel": .string("Attach"), "chips": .list(chips)]))
        XCTAssertTrue(runtime.handle("update", [value]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 400, height: 38))
    }

    func testGeometry() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, chips: [chip("a", "Think", toggle: true, icon: true), chip("b", "Model", toggle: false, icon: false)])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("attach", in: runtime.root))), CGRect(x: 2, y: 3, width: 32, height: 32), legacyBehaviors[0])
        let first = frameInRoot(try XCTUnwrap(element("chip0", in: runtime.root)))
        let second = frameInRoot(try XCTUnwrap(element("chip1", in: runtime.root)))
        XCTAssertEqual(first.minX, 38, accuracy: 0.001, legacyBehaviors[0])
        XCTAssertEqual(first.minY, 5, accuracy: 0.001, legacyBehaviors[0])
        XCTAssertEqual(first.height, 28, legacyBehaviors[0])
        XCTAssertEqual(second.minX, first.maxX + 6, accuracy: 0.001, legacyBehaviors[0])
        let chip0 = try XCTUnwrap(element("chip0", in: runtime.root))
        XCTAssertEqual(chip0.style.pressScale, 1.03, legacyBehaviors[1])
        XCTAssertEqual(chip0.style.hoverColor, ColorRef("#8e8e9333"), legacyBehaviors[1])
        XCTAssertEqual(chip0.style.accessibilityLabel, "Think", legacyBehaviors[5])
    }

    func testClicksAndMenus() throws {
        var calls: [(String, [Value])] = []
        let runtime = try runtime(calls: { calls.append(($0, $1)) })
        update(runtime, chips: [chip("a", "Think", toggle: true, icon: true), chip("b", "Model", toggle: false, icon: false)])
        let toggle = try XCTUnwrap(element("chip0", in: runtime.root))
        let menu = try XCTUnwrap(element("chip1", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(toggle.style.onTap), on: toggle)
        XCTAssertEqual(calls.last?.0, "chatChips.toggle", legacyBehaviors[2])
        XCTAssertEqual(calls.last?.1, [.int(0)], legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(toggle.style.onMenu), on: toggle)
        runtime.perform(action: try XCTUnwrap(toggle.style.onLongPress), on: toggle)
        XCTAssertEqual(calls.count, 1, legacyBehaviors[2])
        for action in [menu.style.onTap, menu.style.onMenu, menu.style.onLongPress] {
            runtime.perform(action: try XCTUnwrap(action), on: menu)
        }
        XCTAssertEqual(calls.dropFirst().map { $0.0 }, ["ui.menu", "ui.menu", "ui.menu"], legacyBehaviors[2])
        let attach = try XCTUnwrap(element("attach", in: runtime.root))
        for action in [attach.style.onTap, attach.style.onMenu, attach.style.onLongPress] {
            runtime.perform(action: try XCTUnwrap(action), on: attach)
        }
        XCTAssertEqual(calls.suffix(3).map { $0.0 }, ["ui.menu", "ui.menu", "ui.menu"], legacyBehaviors[3])
        XCTAssertTrue(runtime.handle("picked", [.int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last?.0, "chatChips.pick", legacyBehaviors[4])
        XCTAssertEqual(attach.style.accessibilityLabel, "Attach", legacyBehaviors[5])
    }
}
