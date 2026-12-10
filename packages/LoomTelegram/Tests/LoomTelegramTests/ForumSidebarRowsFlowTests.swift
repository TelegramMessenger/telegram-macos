import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ForumSidebarRowsFlowTests: XCTestCase {
    private final class Events: LoomRuntimeDelegate {
        var actions: [(String, [Value])] = []
        var menuItems: [Value] = []

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            actions.append((name, args))
        }
    }

    private final class FixedMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, CGFloat(max(element.style.text.count, 1) * 7)), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private func makeScreen() throws -> (LoomRuntime, Document, Events) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/forum.sidebar.rows.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let events = Events()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.menu") { args, _ in
            if args.count >= 2 { events.menuItems.append(args[1]) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())).encoded(), limits: .bundled)
        let runtime = LoomRuntime(
            document: document,
            environment: DefaultEnvironment(strings: ["ChatList.Monoforum.Holder": "direct"]),
            initialState: [:],
            lazy: true,
            libraries: libraries,
            trust: .app
        )
        runtime.delegate = events
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document, events)
    }

    private func makeRow(
        id: String,
        title: String,
        text: String = "Hello",
        date: String = "12:00",
        avatar: String = "peer:1",
        topicIcon: String = "",
        inset: Double = 70,
        badge: String = "",
        badgeMuted: Bool = false,
        pinned: Bool = false,
        typing: String = "",
        activityText: String = "",
        next: String = ""
    ) -> Value {
        let activity: Value = typing.isEmpty ? .null : .record([
            "text": .string(activityText),
            "kind": .int(1),
            "width": .double(26),
            "height": .double(20),
            "top": .double(-4),
        ])
        return .record([
            "id": .string(id),
            "title": .string(title),
            "label": .string(badge.isEmpty ? title : "\(title), \(badge)"),
            "secret": .bool(false),
            "status": .string(""),
            "statusWidth": .int(16),
            "mark": .string(""),
            "muted": .bool(false),
            "monoforum": .bool(false),
            "closed": .bool(false),
            "state": .string(""),
            "date": .string(date),
            "titleGap": .double(0),
            "titleAdornmentGap": .double(0),
            "titleDateGap": .double(0),
            "sender": .spans(.empty),
            "topic": .string(""),
            "senderMax": .double(0),
            "topicMax": .double(0),
            "text": .spans(LoomParsedSpans(plain: text)),
            "mediaPreviews": .list([]),
            "storyReply": .bool(false),
            "typing": .string(typing),
            "activity": activity,
            "badge": .string(badge),
            "badgeWidth": .double(badge.isEmpty ? 0 : 20),
            "badgeMuted": .bool(badgeMuted),
            "mention": .bool(false),
            "gram": .bool(false),
            "reaction": .bool(false),
            "poll": .bool(false),
            "assistant": .bool(false),
            "pinned": .bool(pinned),
            "topicIcon": .string(topicIcon),
            "ring": .string(""),
            "avatar": .string(avatar),
            "online": .bool(false),
            "live": .bool(false),
            "liveTop": .double(0),
            "timer": .string(""),
            "peerId": .string("1"),
            "star": .bool(false),
            "call": .bool(false),
            "inset": .double(inset),
            "next": .string(next),
        ])
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        var all: [Element] = []
        func collect(_ element: Element) {
            all.append(element)
            for index in 0..<element.rowCount { _ = runtime.realize(element, row: index) }
            element.children.forEach(collect)
        }
        collect(runtime.root)
        return all
    }

    private func absoluteFrame(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.layoutParent
        while let ancestor = parent {
            frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
            parent = ancestor.layoutParent
        }
        return frame
    }

    private func descendants(of root: Element) -> [Element] {
        var out: [Element] = []
        root.forEachDescendant { out.append($0) }
        return out
    }

    func testLazyListRendersRootAndTopicRowsInOrderWithSelectionAndActivity() throws {
        let (runtime, document, _) = try makeScreen()
        XCTAssertEqual(document.meta["background"], .string("clear"))
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))

        let rows: [Value] = [
            makeRow(id: "root", title: "All Messages", text: "Latest", avatar: "peer:100", inset: 70, next: "t.1"),
            makeRow(id: "t.1", title: "General", text: "Welcome", avatar: "", topicIcon: ":0:0:1:General", inset: 50, badge: "3", pinned: true, next: "t.2"),
            makeRow(id: "t.2", title: "Design", text: "", avatar: "", topicIcon: ":42:1:0:Design", inset: 50, typing: "sig1", activityText: "Alice is typing", next: ""),
        ]
        XCTAssertTrue(runtime.handle("update", [.list(rows), .string("t.1")]))
        _ = runtime.flush()

        let all = elements(runtime)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 420))

        let scroll = try XCTUnwrap(all.first { $0.style.id == "forum.sidebar.rows.list" })
        XCTAssertEqual(scroll.kind, .scroll)
        let list = try XCTUnwrap(all.first { $0.kind == .list })
        let forEach = try XCTUnwrap(list.children.first { $0.kind == .forEach })
        XCTAssertEqual(forEach.rowCount, 3)

        let rootRow = try XCTUnwrap(all.first { $0.style.id == "root" })
        let generalRow = try XCTUnwrap(all.first { $0.style.id == "t.1" })
        let designRow = try XCTUnwrap(all.first { $0.style.id == "t.2" })
        XCTAssertEqual(rootRow.frame.height, 70)
        XCTAssertEqual(generalRow.frame.height, 70)
        XCTAssertEqual(designRow.frame.height, 70)
        XCTAssertEqual(absoluteFrame(rootRow).minY, 0)
        XCTAssertEqual(absoluteFrame(generalRow).minY, 70)
        XCTAssertEqual(absoluteFrame(designRow).minY, 140)

        XCTAssertTrue(descendants(of: generalRow).contains { $0.style.background == .token("listSelection") })
        XCTAssertFalse(descendants(of: rootRow).contains { $0.style.background == .token("listSelection") })
        XCTAssertFalse(descendants(of: rootRow).contains { $0.kind == .divider })
        XCTAssertFalse(descendants(of: generalRow).contains { $0.kind == .divider })
        XCTAssertTrue(descendants(of: designRow).contains { $0.kind == .divider })
        XCTAssertTrue(descendants(of: generalRow).contains { $0.kind == .media && $0.style.image == "chatlist-topic:1:0:0:1:General" })
        XCTAssertTrue(descendants(of: designRow).contains { $0.kind == .media && $0.style.image == "chatlist-activity:t.2#sig1:0" })
        XCTAssertTrue(descendants(of: designRow).contains { $0.kind == .text && $0.style.text == "Alice is typing" })
    }

    func testTapOpenAndContextMenuActions() throws {
        let (runtime, _, events) = try makeScreen()
        let rows: [Value] = [
            makeRow(id: "root", title: "All Messages", next: "t.5"),
            makeRow(id: "t.5", title: "Release", topicIcon: ":0:2:0:Release", inset: 50, next: ""),
        ]
        XCTAssertTrue(runtime.handle("update", [.list(rows), .string("root")]))
        _ = runtime.flush()
        let all = elements(runtime)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 300))

        let rootRow = try XCTUnwrap(all.first { $0.style.id == "root" })
        let topicRow = try XCTUnwrap(all.first { $0.style.id == "t.5" })

        runtime.perform(action: try XCTUnwrap(rootRow.style.onTap), on: rootRow)
        runtime.perform(action: try XCTUnwrap(topicRow.style.onTap), on: topicRow)
        runtime.perform(action: try XCTUnwrap(topicRow.style.onMenu), on: topicRow)
        _ = runtime.flush()

        XCTAssertEqual(events.actions.map(\.0), ["open", "open", "menu"])
        XCTAssertEqual(events.actions[0].1, [.string("root")])
        XCTAssertEqual(events.actions[1].1, [.string("t.5")])
        XCTAssertEqual(events.actions[2].1, [.string("t.5")])

        XCTAssertTrue(runtime.handle("setContextMenuRow", [.string("t.5")]))
        _ = runtime.flush()
        let refreshed = elements(runtime)
        let litTopic = try XCTUnwrap(refreshed.first { $0.style.id == "t.5" })
        XCTAssertTrue(descendants(of: litTopic).contains { $0.style.background == .token("highlight") })

        let items: Value = .list([.record(["id": .string("pin"), "title": .string("Pin")])])
        XCTAssertTrue(runtime.handle("rowMenuItems", [items]))
        XCTAssertEqual(events.menuItems, [items])
        XCTAssertTrue(runtime.handle("rowMenuPick", [.string("pin")]))
        XCTAssertTrue(runtime.handle("rowMenuHover", [.string("pin")]))
        XCTAssertEqual(events.actions.suffix(2).map(\.0), ["rowMenuPick", "rowMenuHover"])
        XCTAssertEqual(events.actions.last?.1, [.string("pin")])
    }
}
