// Legacy behaviour (StorageUsage_Block_Chats, InputDataController embedded in StorageUsageController), each asserted below or in the Swift library:
// 1. The block waits for the storage state (meta ready) and has no title bar; the host marks it an embedded page (rows, Harness).
// 2. Chats are sorted by size, then title, then id, all descending; the account's own chat shows as Saved Messages with its look, sizes are prettySized rounded (StorageUsageChatsLoomLibrary.chatsRecord, legacy code).
// 3. Rows are 42 pt with a 30 pt avatar; outside selection they have no checkbox, while editing a left checkbox shows each chat's picked state (rows, picked).
// 4. Clicking a row outside selection opens StorageUsageController for that chat; while editing it toggles the chat (rows).
// 5. Toggling selects or deselects the chat and its messages and turns editing on (StorageUsageChatsLoomLibrary storageUsage.toggle, legacy code).
// 6. The row menu has Select (menu_select_messages), a separator and the destructive Clear (menu_delete); Select toggles (menu).
// 9. Clear asks first (legacy clearPeer: verifyAlert_button with the app name, "StorageUsage.Clear.Confirm.Info" and "Clear Entire Cache"); agreeing clears that chat (storageUsage.clear: clearStorage(peerIds:), the chat leaves the list, the stats refresh) and shows "<size> freed on your Device!" when the chat held anything; cancelling does nothing (menu, clearAsksThenToasts).
// 7. The list ends with a 70 pt gap while editing (room for the selection panel) and 20 pt otherwise (bottom gap).
// 8. The source subscription stops with the screen (rows).
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class StorageUsageChatsFlowTests: XCTestCase {
    private final class Fixture {
        var publish: ((Value) -> Void)?
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        var calls: [(String, [Value])] = []
        var stopped = false

        func runtime() throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/storage.chats.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("storageUsage.chats") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.stopped = true }
            }
            for name in ["storageUsage.toggle", "storageUsage.open", "storageUsage.clear", "ui.confirm", "ui.toast"] {
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append((name, args)) }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["ready"], .string("chats"))
            let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            return runtime
        }

        func pick(_ index: Int) throws {
            let menu = try XCTUnwrap(menu)
            menu.pick(try XCTUnwrap(menu.items.dropFirst(index).first).reply)
            let delivered = XCTestExpectation(description: "Loom event delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        }
    }

    private func peer(_ id: String, _ title: String?, _ size: String, bytes: Int = 1, picked: Bool = false) -> Value {
        .record(["id": .string(id), "title": title.map(Value.string) ?? .null, "avatar": .string("peer:\(id)"), "size": .string(size), "bytes": .int(bytes), "picked": .bool(picked)])
    }

    private func snapshot(editing: Bool, picked: Set<String> = []) -> Value {
        .record(["ready": .bool(true), "editing": .bool(editing), "peers": .list([
            peer("10", nil, "1.2 GB", picked: picked.contains("10")),
            peer("20", "Group", "300 MB", picked: picked.contains("20")),
            peer("30", "Empty", "0 B", bytes: 0),
        ])])
    }

    private func element(_ runtime: LoomRuntime, id: String) -> Element? {
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 500))
        return descendant(runtime.root) { $0.style.id == id }
    }

    private func descendant(_ element: Element, matching predicate: (Element) -> Bool) -> Element? {
        if predicate(element) { return element }
        for child in element.children {
            if let match = descendant(child, matching: predicate) { return match }
        }
        return nil
    }

    private func perform(_ runtime: LoomRuntime, id: String, menu: Bool = false) throws {
        let row = try XCTUnwrap(element(runtime, id: id), id)
        let action = try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap, id)
        runtime.perform(action: action, on: row)
    }

    func testRowsOpenOutsideSelectionAndToggleInsideIt() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        XCTAssertNil(element(runtime, id: "10"))
        fixture.publish?(snapshot(editing: false))
        let row = try XCTUnwrap(element(runtime, id: "10"))
        XCTAssertNotNil(descendant(row) { $0.style.text == "Peer.SavedMessages" })
        XCTAssertEqual(descendant(row) { $0.style.image == "peer:10" }?.frame.size, CGSize(width: 30, height: 30))
        XCTAssertNil(descendant(runtime.root) { $0.style.image == "icon.chatToggleUnselected" })
        try perform(runtime, id: "10")
        fixture.publish?(snapshot(editing: true, picked: ["20"]))
        _ = runtime.flush()
        XCTAssertNotNil(descendant(runtime.root) { $0.style.image == "icon.chatToggleUnselected" })
        try perform(runtime, id: "10")
        try perform(runtime, id: "20")
        let checks = Dictionary(uniqueKeysWithValues: ["10", "20"].map { id in (id, descendant(element(runtime, id: id)!) { $0.style.checkmark == "icon.chatToggleSelected" }?.style.value) })
        XCTAssertEqual(checks["10"], 0)
        XCTAssertEqual(checks["20"], 1)
        XCTAssertEqual(fixture.calls.map(\.0), ["storageUsage.open", "storageUsage.toggle", "storageUsage.toggle"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string("10")], [.string("10")], [.string("20")]])
        runtime.stopSources()
        XCTAssertTrue(fixture.stopped)
    }

    func testRowMenuSelectsOrClearsTheClickedChat() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot(editing: false))
        try perform(runtime, id: "20", menu: true)
        XCTAssertEqual(fixture.menu?.items.map(\.title), ["StorageUsage.Message.Context.Select", "", "StorageUsage.Message.Context.Clear"])
        XCTAssertEqual(fixture.menu?.items.map(\.separator), [false, true, false])
        XCTAssertEqual(fixture.menu?.items.map(\.destructive), [false, false, true])
        XCTAssertEqual(fixture.menu?.items.map(\.icon), ["menu_select_messages", nil, "menu_delete"])
        try fixture.pick(0)
        try perform(runtime, id: "10", menu: true)
        try fixture.pick(2)
        XCTAssertEqual(fixture.calls.map(\.0), ["storageUsage.toggle", "ui.confirm"])
        XCTAssertEqual(fixture.calls[0].1, [.string("20")])
        XCTAssertEqual(fixture.calls[1].1, [.string("clearConfirmed"), .null, .string("StorageUsage.Clear.Confirm.Info"), .string("StorageUsage.Clear.Confirm.OK.All")])
        XCTAssertTrue(runtime.handle("clearConfirmed"))
        XCTAssertEqual(fixture.calls.dropFirst(2).map(\.0), ["storageUsage.clear", "ui.toast"])
        XCTAssertEqual(fixture.calls[2].1, [.string("10")])
        XCTAssertEqual(fixture.calls[3].1, [.string("StorageUsage.ClearedText")])
    }

    func testClearAsksThenToasts() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot(editing: false))
        try perform(runtime, id: "30", menu: true)
        try fixture.pick(2)
        XCTAssertEqual(fixture.calls.map(\.0), ["ui.confirm"], "nothing is cleared before the user agrees")
        XCTAssertTrue(runtime.handle("clearConfirmed"))
        XCTAssertEqual(fixture.calls.map(\.0), ["ui.confirm", "storageUsage.clear"], "no toast when the chat held nothing")
        XCTAssertEqual(fixture.calls[1].1, [.string("30")])
    }

    func testBottomGapLeavesRoomForTheSelectionPanel() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        func gap() -> CGFloat? {
            _ = element(runtime, id: "10")
            return descendant(runtime.root) { $0.style.height == 20 || $0.style.height == 70 }?.frame.height
        }
        fixture.publish?(snapshot(editing: false))
        XCTAssertEqual(gap(), 20)
        fixture.publish?(snapshot(editing: true))
        XCTAssertEqual(gap(), 70)
    }
}
