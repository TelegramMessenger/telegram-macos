import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputAccessoryFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputAccessory.updateLayout: the dismiss button sits 6 pt from the trailing edge, vertically centred with centerFrameY rounding; the panel (container) starts 10 pt in and fills the rest",
        "Click on the dismiss button runs its handler: drop the reply, forward or suggested post, cancel editing, hide the link preview",
        "Click on a reply or suggested post panel runs the container's click handler (scroll to the message, edit the suggestion)",
        "Click on a link preview, edit or forward panel (no click handler) shows the context menu, as Control.mouseUp does with only a contextMenu",
        "Right click, Control-click and long press show the context menu on every panel",
        "A picked menu item runs the ContextMenuItem handler of the menu it came from",
        "VoiceOver reads the dismiss button as Discard prepared content",
        "A plain classic reply (ReplyModel, no media, solid name colour) draws as ChatAccessoryView does: the quote line 2 pt wide at the panel's leading edge from topOffset, the header at (leftInset + mediaInset, topOffset + 2) and the message under it, both one line in their measured widths, the quote icon 2 pt from the trailing and top edges",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void, menu: @escaping () -> Value = { .list([]) }) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.accessory.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["chatAccessory.tap", "chatAccessory.dismiss", "chatAccessory.pick", "ui.menu"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        libraries.implement("chatAccessory.menu") { _ in menu() }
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

    private func update(_ runtime: LoomRuntime, width: Double = 380, height: Double = 42, hasTap: Bool, content: Value = .string("")) {
        let iconW = 24.0, iconH = 24.0
        let value: Value = .record(LoomRecord([
            "width": .double(width), "height": .double(height), "dismiss": .string("chatAccessory:dismiss:1"),
            "dismissX": .double(width - iconW - 6), "dismissY": .double(((height - iconH) / 2).rounded()),
            "dismissW": .double(iconW), "dismissH": .double(iconH), "hasTap": .bool(hasTap), "dismissLabel": .string("Discard prepared content"), "content": content,
        ]))
        XCTAssertTrue(runtime.handle("update", [value]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: height))
    }

    func testGeometry() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, height: 43, hasTap: true)
        let dismiss = frameInRoot(try XCTUnwrap(element("dismiss", in: runtime.root)))
        XCTAssertEqual(dismiss.maxX, 374, accuracy: 0.0001, legacyBehaviors[0])
        XCTAssertEqual(dismiss.minY, 10, accuracy: 0.0001, legacyBehaviors[0])
        XCTAssertEqual(dismiss.size, CGSize(width: 24, height: 24), legacyBehaviors[0])
        let panel = frameInRoot(try XCTUnwrap(element("panel", in: runtime.root)))
        XCTAssertEqual(panel, CGRect(x: 10, y: 0, width: 370, height: 43), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("dismiss", in: runtime.root)).style.accessibilityLabel, "Discard prepared content", legacyBehaviors[6])
    }

    func testDismissAndTap() throws {
        var calls: [String] = []
        let runtime = try runtime(calls: { name, _ in calls.append(name) })
        update(runtime, hasTap: true)
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertEqual(calls, ["chatAccessory.dismiss"], legacyBehaviors[1])
        let panel = try XCTUnwrap(element("panel", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(panel.style.onTap), on: panel)
        XCTAssertEqual(calls, ["chatAccessory.dismiss", "chatAccessory.tap"], legacyBehaviors[2])
    }

    func testMenusAndPick() throws {
        var calls: [(String, [Value])] = []
        let items: Value = .list([.record(LoomRecord(["title": .string("Below the message"), "id": .int(0), "icon": .string("menu_check_selected")]))])
        let runtime = try runtime(calls: { calls.append(($0, $1)) }, menu: { items })
        update(runtime, hasTap: false)
        let panel = try XCTUnwrap(element("panel", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(panel.style.onTap), on: panel)
        XCTAssertEqual(calls.map { $0.0 }, ["ui.menu"], legacyBehaviors[3])
        XCTAssertEqual(calls.first?.1, [.string("accessoryPicked"), items], legacyBehaviors[3])
        runtime.perform(action: try XCTUnwrap(panel.style.onMenu), on: panel)
        runtime.perform(action: try XCTUnwrap(panel.style.onLongPress), on: panel)
        XCTAssertEqual(calls.map { $0.0 }, ["ui.menu", "ui.menu", "ui.menu"], legacyBehaviors[4])
        update(runtime, hasTap: true)
        let tappable = try XCTUnwrap(element("panel", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(tappable.style.onMenu), on: tappable)
        runtime.perform(action: try XCTUnwrap(tappable.style.onLongPress), on: tappable)
        XCTAssertEqual(calls.map { $0.0 }, ["ui.menu", "ui.menu", "ui.menu", "ui.menu", "ui.menu"], legacyBehaviors[4])
        XCTAssertTrue(runtime.handle("accessoryPicked", [.int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last?.0, "chatAccessory.pick", legacyBehaviors[5])
        XCTAssertEqual(calls.last?.1, [.int(0)], legacyBehaviors[5])
    }

    func testPlainReplyContent() throws {
        let runtime = try runtime(calls: { _, _ in })
        let content: Value = .record(LoomRecord([
            "line": .string("chatAccessory:line:1:76"), "lineX": .double(10), "lineY": .double(0), "lineH": .double(38),
            "header": .list([.record(LoomRecord(["text": .string("Reply to Alice"), "size": .double(13), "weight": .string("medium"), "color": .string("#3e88f7ff")]))]),
            "headerX": .double(18), "headerY": .double(2), "headerW": .double(90),
            "message": .list([.record(LoomRecord(["text": .string("See you"), "size": .double(13), "weight": .string("regular"), "color": .string("#000000ff")]))]),
            "messageX": .double(18), "messageY": .double(19), "messageW": .double(50),
            "quote": .string("chatAccessory:quote:1"), "quoteX": .double(372), "quoteY": .double(2), "quoteW": .double(6), "quoteH": .double(6),
            "poll": .string(""), "pollX": .double(0), "pollY": .double(0), "pollW": .double(0), "pollH": .double(0),
            "label": .string("Reply to Alice. See you"),
        ]))
        update(runtime, height: 38, hasTap: true, content: content)
        let images = all(in: runtime.root) { $0.kind == .image }
        XCTAssertEqual(images.map { $0.style.image }, ["chatAccessory:line:1:76", "chatAccessory:quote:1", "chatAccessory:dismiss:1"], legacyBehaviors[7])
        XCTAssertEqual(frameInRoot(images[0]), CGRect(x: 10, y: 0, width: 2, height: 38), legacyBehaviors[7])
        XCTAssertEqual(frameInRoot(images[1]), CGRect(x: 372, y: 2, width: 6, height: 6), legacyBehaviors[7])
        let texts = all(in: runtime.root) { $0.kind == .text }
        XCTAssertEqual(texts.count, 2, legacyBehaviors[7])
        XCTAssertEqual(frameInRoot(texts[0]).origin, CGPoint(x: 18, y: 2), legacyBehaviors[7])
        XCTAssertEqual(frameInRoot(texts[1]).origin, CGPoint(x: 18, y: 19), legacyBehaviors[7])
        XCTAssertEqual(texts.map { $0.style.lineLimit }, [1, 1], legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(element("panel", in: runtime.root)).style.accessibilityLabel, "Reply to Alice. See you", legacyBehaviors[7])
        update(runtime, height: 38, hasTap: true)
        XCTAssertTrue(all(in: runtime.root) { $0.kind == .text }.isEmpty, legacyBehaviors[7])
    }

    private func all(in root: Element, _ matches: (Element) -> Bool) -> [Element] {
        (matches(root) ? [root] : []) + root.children.flatMap { all(in: $0, matches) }
    }

    func testPollReplyContent() throws {
        let runtime = try runtime(calls: { _, _ in })
        let content: Value = .record(LoomRecord([
            "line": .string("chatAccessory:line:1:76"), "lineX": .double(10), "lineY": .double(0), "lineH": .double(38),
            "header": .list([.record(LoomRecord(["text": .string("Reply to Alice"), "size": .double(13), "weight": .string("medium"), "color": .string("#3e88f7ff")]))]),
            "headerX": .double(18), "headerY": .double(2), "headerW": .double(90),
            "message": .list([.record(LoomRecord(["text": .string("Where shall we meet?"), "size": .double(13), "weight": .string("regular"), "color": .string("#000000ff")]))]),
            "messageX": .double(36), "messageY": .double(19), "messageW": .double(120),
            "quote": .string(""), "quoteX": .double(0), "quoteY": .double(0), "quoteW": .double(0), "quoteH": .double(0),
            "poll": .string("chatAccessory:poll:1"), "pollX": .double(18), "pollY": .double(21), "pollW": .double(14), "pollH": .double(14),
            "label": .string("Reply to Alice. Where shall we meet?"),
        ]))
        update(runtime, height: 38, hasTap: true, content: content)
        let images = all(in: runtime.root) { $0.kind == .image }
        XCTAssertEqual(images.map { $0.style.image }, ["chatAccessory:line:1:76", "chatAccessory:poll:1", "chatAccessory:dismiss:1"], "ChatAccessoryView: a reply to a poll draws the poll icon at (x + mediaInset, under the header, centred on the message line + 1) and moves the message 4 pt after it")
        XCTAssertEqual(frameInRoot(images[1]), CGRect(x: 18, y: 21, width: 14, height: 14))
        let texts = all(in: runtime.root) { $0.kind == .text }
        XCTAssertEqual(frameInRoot(texts[1]).origin.x, 36)
    }
}
