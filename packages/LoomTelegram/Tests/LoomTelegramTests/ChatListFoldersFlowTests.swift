// Legacy behaviour (ChatListRevealItem / ChatListRevealView in PeerListContainerView), each asserted below:
// 1. One tab per folder in order, titles with custom emoji spans, an unread badge (prettyNumber) after the title, accent when the tab is selected or has unmuted unread, muted colour otherwise; VoiceOver label adds the unread count (tabs).
// 2. Clicking a tab opens that folder (setupFilter with the tab), including the selected one (select).
// 3. Hold-and-drag reorders only the movable range (premium from 0, otherwise from 1, up to the agents folder boundary) and saves the new order (move).
// 4. Right click shows the folder's menu, All Chats included; the menu opens in the Loom menu presenter and the picked item runs its legacy handler (menu).
// 5. The selected tab carries the selector and is revealed (centred) in the strip (selection).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListFoldersFlowTests: XCTestCase {
    private final class Calls {
        var selected: [Int] = []
        var moved: [[Int]] = []
        var menus: [Int] = []
        var shown: [[Value]] = []
        var picked: [Int] = []
    }

    private func tab(_ id: Int, _ title: String, badge: String = "", emoji: String? = nil, titleHeight: Int = 19) -> Value {
        var spans: [Value] = [.record(["text": .string(title)])]
        if let emoji {
            spans.append(.record(["text": .string("*"), "emoji": .string(emoji)]))
        }
        return .record([
            "id": .string("\(id)"), "spans": .list(spans), "titleWidth": .int(50), "titleHeight": .int(titleHeight),
            "badgeSpans": .list([.record(["text": .string(badge), "host": .string("badge.\(id)")])]),
            "badgeWidth": .int(badge.isEmpty ? 0 : 20), "badgeHeight": .int(20), "badgeTop": .int(9),
            "label": .string(badge.isEmpty ? title : title + ", " + badge + " unread"),
        ])
    }

    private func makeRuntime(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.folders.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatListChrome.selectFolder") { args, _ in calls.selected.append(args[0].asInt ?? -1) }
        libraries.implementAction("chatListChrome.moveFolder") { args, _ in calls.moved.append(args.map { $0.asInt ?? -1 }) }
        libraries.implementAction("chatListChrome.folderMenu") { args, _ in calls.menus.append(args[0].asInt ?? -1) }
        libraries.implementAction("chatListChrome.menuPick") { args, _ in calls.picked.append(args[0].asInt ?? -1) }
        libraries.implementAction("ui.menu") { args, _ in calls.shown.append(args) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        var result: [Element] = []
        func visit(_ element: Element) {
            result.append(element)
            for index in 0..<element.rowCount {
                _ = runtime.realize(element, row: index)
            }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func find(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        try XCTUnwrap(elements(runtime).first { $0.style.id == id }, id)
    }

    private func texts(_ element: Element) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) {
            if e.kind == .text {
                if let spans = e.style.spans.asList {
                    let text = spans.compactMap { span -> String? in
                        guard case let .record(fields) = span else { return nil }
                        return fields["text"]?.asString
                    }.joined()
                    out.append(text)
                } else {
                    out.append(e.style.spans.isNull ? e.style.text : e.style.spans.text)
                }
            }
            e.children.forEach(visit)
        }
        visit(element)
        return out
    }

    private func load(_ runtime: LoomRuntime, selected: Int = 0, lo: Int = 1, hi: Int = 3) {
        let tabs: Value = .list([tab(0, "All Chats", badge: "12"), tab(1, "Work", badge: "3"), tab(2, "Family", emoji: "5368324170671202286"), tab(3, "Agents")])
        XCTAssertTrue(runtime.handle("folders", [tabs, .int(selected), .int(lo), .int(hi), .bool(true), .bool(true)]))
        _ = runtime.flush()
    }

    func testTabsShowTitlesBadgesAndLabels() throws {
        let runtime = try makeRuntime(Calls())
        load(runtime)
        let all = try find(runtime, "folder.0")
        XCTAssertTrue(texts(all).contains("12"))
        let badge = try XCTUnwrap(elements(runtime).first {
            guard $0.kind == .text, let first = $0.style.spans.asList?.first, case let .record(fields) = first else { return false }
            return fields["host"]?.asString == "badge.0"
        })
        XCTAssertEqual(badge.style.width, 20)
        XCTAssertEqual(badge.style.height, 20)
        XCTAssertEqual(badge.style.offsetY, 9)
        XCTAssertEqual(badge.style.accessibilityRole, "none")
        XCTAssertEqual(all.style.accessibilityLabel, "All Chats, 12 unread")
        XCTAssertEqual(all.style.accessibilityValue, .bool(true))
        XCTAssertEqual(all.style.pressOpacity, 1)
        let work = try find(runtime, "folder.1")
        XCTAssertTrue(texts(work).contains("3"))
        XCTAssertEqual(work.style.accessibilityValue, .bool(false))
        XCTAssertEqual(work.style.pressOpacity, 0.8)
        let family = try find(runtime, "folder.2")
        XCTAssertFalse(texts(family).contains("3"))
        XCTAssertNoThrow(try find(runtime, "folder.3"))
        XCTAssertNil(elements(runtime).first { $0.style.id == "folder.4" })
    }

    func testTitleTallerThanTheStripCentersWithoutAZeroClamp() throws {
        let runtime = try makeRuntime(Calls())
        let list: Value = .list([tab(0, "A\nB\nC", titleHeight: 57)])
        XCTAssertTrue(runtime.handle("folders", [list, 0, 0, 0, true, true]))
        _ = runtime.flush()
        let title = try XCTUnwrap(elements(runtime).first { $0.kind == .text })
        XCTAssertEqual(title.style.height, 57)
        XCTAssertEqual(title.style.offsetY, -9)
        XCTAssertEqual(title.style.accessibilityRole, "none")
    }

    func testClickOpensTheFolderAndRightClickShowsItsMenu() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        load(runtime, selected: 1)
        for id in ["folder.2", "folder.1", "folder.0"] {
            let element = try find(runtime, id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        }
        XCTAssertEqual(calls.selected, [2, 1, 0])
        for id in ["folder.0", "folder.3"] {
            let element = try find(runtime, id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu), on: element)
        }
        XCTAssertEqual(calls.menus, [0, 3])
        let items: Value = .list([.record(["title": .string("Edit Folder"), "icon": .string("menu_edit"), "id": .int(0)]), .record(["separator": .bool(true)]), .record(["title": .string("Delete"), "destructive": .bool(true), "id": .int(1)])])
        XCTAssertTrue(runtime.handle("folderMenuItems", [items]))
        XCTAssertEqual(calls.shown, [[.string("folderMenuPick"), items]])
        XCTAssertTrue(runtime.handle("folderMenuPick", [.int(1)]))
        XCTAssertEqual(calls.picked, [1])
    }

    func testOnlyTheMovableRangeReordersWithAbsoluteIndexes() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        load(runtime, lo: 1, hi: 3)
        let loops = elements(runtime).filter { $0.style.onMove != nil }
        XCTAssertEqual(loops.count, 1)
        runtime.perform(action: try XCTUnwrap(loops[0].style.onMove), on: loops[0], arguments: [0, 1])
        XCTAssertEqual(calls.moved, [[1, 2]])
        load(runtime, lo: 0, hi: 3)
        let premium = elements(runtime).filter { $0.style.onMove != nil }
        runtime.perform(action: try XCTUnwrap(premium.first?.style.onMove), on: premium[0], arguments: [0, 2])
        XCTAssertEqual(calls.moved, [[1, 2], [0, 2]])
    }

    func testSelectorFollowsTheSelectedTab() throws {
        let runtime = try makeRuntime(Calls())
        load(runtime, selected: 2)
        let selectors = elements(runtime).filter { $0.style.matchedGeometry == "tabsel.folders" }
        XCTAssertEqual(selectors.count, 1)
        var node: Element? = selectors.first
        while let current = node, current.style.id != "folder.2" { node = current.parent }
        XCTAssertNotNil(node)
    }

    func testStripStaysAtLeadingEdgeUntilSelectedContentChanges() throws {
        let runtime = try makeRuntime(Calls())
        let list: Value = .list([tab(0, "All Chats"), tab(17, "Work"), tab(42, "Family")])
        XCTAssertTrue(runtime.handle("folders", [list, 2, 1, 3, false, false]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime).first(where: { $0.kind == .hscroll })?.style.text, "folder.start")
        XCTAssertEqual(try find(runtime, "folder.42").style.accessibilityValue, .bool(true))

        XCTAssertTrue(runtime.handle("folders", [list, 2, 1, 3, true, false]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime).first(where: { $0.kind == .hscroll })?.style.text, "")

        XCTAssertTrue(runtime.handle("folders", [list, 2, 1, 3, true, true]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime).first(where: { $0.kind == .hscroll })?.style.text, "folder.center.42")
        XCTAssertNoThrow(try find(runtime, "folder.center.42"))

        XCTAssertTrue(runtime.handle("folders", [list, 2, 1, 3, true, true]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime).first(where: { $0.kind == .hscroll })?.style.text, "folder.42")
    }
}
