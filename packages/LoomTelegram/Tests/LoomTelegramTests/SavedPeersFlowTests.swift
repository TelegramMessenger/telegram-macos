// Legacy behaviour (SavedPeersController and ChatListRowItem in .savedMessages mode), each asserted below:
// 1. chatListViewForLocation(.savedMessagesChats) with hidden chats applied lists the saved chats, newest first (opens).
// 2. Clicking a saved chat with a thread pushes its Saved Messages thread; a row without one does nothing (opens).
// 3. The media search field searches searchLocalSavedMessagesPeers; matches are 40 pt peer rows with verified badges that open the peer's thread; no matches shows the empty-search row; an empty query returns to the list (opens/search).
// 4. Right click: no menu when the account is frozen (menuAllowed); a hidden chat gets Show in Main List (unhide); My Notes gets Open in Window; then Pin/Unpin, Preview and Delete; the menu-open analytics event (menu).
// 5. Pin toggles the pin and shows the pin-limit error as an alert (menu).
// 6. Delete asks for confirmation and deletes only after it (menu).
// 7. Pinned rows can be dragged among themselves; the drop saves setForumChannelPinnedTopics with the pinned thread order and leaves the other rows in place (reorder).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class SavedPeersFlowTests: XCTestCase {
    private final class Calls {
        var updateQuery: ((Value) -> Void)?
        var searches: [String] = []
        var markRequests: [[Value]] = []
        var opened: [Value] = []
        var menuEvents: [Value] = []
        var menu: [Value] = []
        var previewCount = 0
        var windowCount = 0
        var pin: [Value] = []
        var reordered: [Value] = []
        var unhidden: [Value] = []
        var confirmation: [Value] = []
        var deleted: [Value] = []
        var alert: [Value] = []
        var isFrozen = false
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(fields)? = value else { return nil }
        return fields[key]
    }

    private func chat(_ id: String, thread: String?, pinned: Bool = false) -> Value {
        .record([
            "id": .string(id), "threadId": thread.map(Value.string) ?? .null,
            "avatar": .string("peer:" + id), "title": .string("Chat " + id),
            "text": .string("Saved message"), "date": .string("09:30"),
            "pinned": .bool(pinned), "muted": .bool(false),
        ])
    }

    private func makeRuntime(_ calls: Calls, privateSpace: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chatlist.savedpeers.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.saved") { [self] _, _, update in
            update(.record(["ready": .bool(true), "accountPeerId": "2", "privateSpace": .bool(privateSpace), "items": .list([
                chat("3", thread: nil),
                chat("2", thread: "202", pinned: true),
                chat("1", thread: "101", pinned: true),
            ])]))
            return {}
        }
        libraries.implementSource("savedPeers.query") { _, _, update in
            calls.updateQuery = update
            update(.string(""))
            return { calls.updateQuery = nil }
        }
        libraries.implementSource("savedPeers.search") { args, _, update in
            let query = args[0].text
            calls.searches.append(query)
            let items: [Value] = query == "alice" ? [
                .record(["id": .string("7"), "names": .list([.string("Alice"), .null, .null])]),
            ] : []
            let search = DispatchWorkItem {
                update(.record(["query": .string(query), "items": .list(items)]))
            }
            DispatchQueue.main.async(execute: search)
            return { search.cancel() }
        }
        libraries.implementSource("peers.get") { args, _, update in
            calls.markRequests.append(args[0].asList ?? [])
            update(.list([.record(["id": .string("7"), "badge": .string("icon.peerVerified")])]))
            return {}
        }
        libraries.implementAction("chatList.openSaved") { args, _ in calls.opened += args }
        libraries.implement("savedPeers.isFrozen") { _ in .bool(calls.isFrozen) }
        libraries.implementAction("savedPeers.trackMenu") { args, _ in calls.menuEvents += args }
        libraries.implementAction("ui.menu") { args, _ in
            XCTAssertEqual(args[0], .string("picked"))
            calls.menu = args[1].asList ?? []
        }
        libraries.implementAction("savedPeers.preview") { _, _ in calls.previewCount += 1 }
        libraries.implementAction("savedPeers.openInWindow") { _, _ in calls.windowCount += 1 }
        libraries.implementAction("savedPeers.pin") { args, call in
            calls.pin = args
            call.send("pinError", [.int(2)])
        }
        libraries.implementAction("savedPeers.reorder") { args, _ in calls.reordered = args[0].asList ?? [] }
        libraries.implementAction("savedPeers.unhide") { args, _ in calls.unhidden = args }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmation = args }
        libraries.implementAction("savedPeers.delete") { args, _ in calls.deleted = args }
        libraries.implementAction("ui.info") { args, _ in calls.alert = args }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                               modules: LoomModules.fileResolver(root: directory)).encoded())
        let runtime = LoomRuntime(document: document, environment: try EnglishFlowEnvironment(), libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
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

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(elements(runtime).first { $0.style.id == id }, id)
        let action = try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id)
        runtime.perform(action: action, on: element)
    }

    private func waitForMainQueue() {
        let delivered = expectation(description: "Loom callbacks delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    private func search(_ query: String, calls: Calls, runtime: LoomRuntime) {
        calls.updateQuery?(.string(query))
        _ = runtime.flush()
        waitForMainQueue()
    }

    func testOpensSavedThreadsAndSearchMatches() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        try tap(runtime, "1")
        try tap(runtime, "3")
        XCTAssertEqual(calls.opened, [.string("101")])

        search("alice", calls: calls, runtime: runtime)
        try tap(runtime, "search-7")
        try tap(runtime, "search-7", menu: true)
        XCTAssertEqual(calls.opened, [.string("101"), .string("7")])
        XCTAssertEqual(calls.markRequests.last, [.string("7")])
        XCTAssertTrue(calls.menuEvents.isEmpty)

        search("unknown", calls: calls, runtime: runtime)
        XCTAssertTrue(elements(runtime).contains { $0.style.id == "empty-search" })
        XCTAssertEqual(field(runtime.value(of: "matches"), "items"), .list([]))
        search("", calls: calls, runtime: runtime)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "empty-search" })
        try tap(runtime, "2")
        XCTAssertEqual(calls.opened.last, .string("202"))
        XCTAssertEqual(calls.searches, ["", "alice", "unknown", ""])
    }

    func testContextMenuPinUnhideAndConfirmedDeletion() throws {
        let calls = Calls()
        let privateRuntime = try makeRuntime(calls, privateSpace: true)
        calls.isFrozen = true
        try tap(privateRuntime, "1", menu: true)
        XCTAssertTrue(calls.menu.isEmpty)

        calls.isFrozen = false
        try tap(privateRuntime, "1", menu: true)
        XCTAssertEqual(calls.menu.compactMap { field($0, "id")?.asString }, ["unhide", "pin", "preview", "delete"])
        XCTAssertTrue(privateRuntime.handle("picked", [.string("unhide")]))
        XCTAssertEqual(calls.unhidden, [.string("1")])

        let runtime = try makeRuntime(calls)
        try tap(runtime, "2", menu: true)
        XCTAssertEqual(calls.menu.compactMap { field($0, "id")?.asString }, ["window", "pin", "preview", "delete"])
        XCTAssertTrue(runtime.handle("picked", [.string("pin")]))
        XCTAssertEqual(calls.pin, [.string("2"), .bool(true)])
        waitForMainQueue()
        XCTAssertEqual(calls.alert, [.string("Sorry, you can only pin 2 topics to the top. Unpin some that are currently pinned.")])

        try tap(runtime, "2", menu: true)
        XCTAssertTrue(runtime.handle("picked", [.string("window")]))
        XCTAssertEqual(calls.windowCount, 1)
        try tap(runtime, "1", menu: true)
        XCTAssertTrue(runtime.handle("picked", [.string("preview")]))
        XCTAssertEqual(calls.previewCount, 1)

        try tap(runtime, "1", menu: true)
        XCTAssertTrue(runtime.handle("picked", [.string("delete")]))
        XCTAssertEqual(calls.menuEvents.last, .string("delete"))
        XCTAssertEqual(calls.confirmation.first, .string("deleteConfirmed"))
        XCTAssertTrue(calls.deleted.isEmpty)
        XCTAssertTrue(runtime.handle("deleteConfirmed"))
        XCTAssertEqual(calls.deleted, [.string("1")])
        XCTAssertEqual(runtime.value(of: "menuId"), .string(""))
        XCTAssertEqual(runtime.value(of: "deleteId"), .string(""))
    }

    func testPinnedRowsReorderWithoutMovingRecentRows() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let pinned = try XCTUnwrap(elements(runtime).first { $0.style.onMove != nil })
        XCTAssertFalse(pinned.isLazy)
        XCTAssertTrue(elements(runtime).contains { $0.isLazy && $0.rowCount == 1 })
        runtime.performMove(pinned, from: 0, to: 1)
        XCTAssertEqual(calls.reordered, [.string("2"), .string("1")])
        XCTAssertEqual(elements(runtime).map(\.style.id).filter { ["1", "2", "3"].contains($0) }, ["2", "1", "3"])
    }
}
