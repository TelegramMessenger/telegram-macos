// Legacy behaviour (DataStorageExceptions, InputDataController), each asserted below or in the Swift library:
// 1. The title follows the category (host); analytics screen settings.storage_usage.exceptions; app trust; the screen waits for the list (meta, apps only).
// 2. The list is the account's cache exceptions whose peers resolve, minus hidden chats (StorageExceptionsLoomLibrary.exceptions and the HiddenChats filter, legacy code).
// 3. Only the category's chats show: private chats and stories take users and bots, groups take groups, supergroups and gigagroups, channels take broadcasts (category filter).
// 4. The accent Add row is titled by category (stories uses the stories title, as legacy) and opens the add-exception modal, which saves the picked chats as Forever exceptions (add, StorageExceptionsLoomLibrary storageExceptions.add).
// 5. Each row shows the keep period: up to 1 day, 1 week, 31 days, otherwise Never (category filter, keep boundaries).
// 6. A row's menu offers 1 day, 1 week, 1 month (31 days), Forever and, after a separator, the destructive Remove; a period updates that exception, Remove deletes it (menu).
// 7. Edit/Done on the bar toggles editing; while editing rows show the delete button, which removes that exception, and a tap opens no menu (editing).
// 8. Remove All shows only with exceptions in the category, asks for confirmation (Alert.Yes) and removes only the category's exceptions (remove all, empty state).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StorageExceptionsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("DataUsageUI/Sources/DataUsageUI/Loom/storage.exceptions.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private func barTitle(_ runtime: LoomRuntime) -> String? {
        guard case let .record(bar)? = runtime.value(of: "bar") else { return nil }
        return bar["title"]?.text
    }

    private func peer(_ id: String, kind: String, timeout: Int) -> Value {
        .record(["id": .string(id), "title": .string("P" + id), "avatar": .string("peer:" + id), "kind": .string(kind), "timeout": .int(timeout)])
    }

    private final class Harness {
        var calls: [String] = []
        var menus: [[String]] = []
        var reply: Value = .null
        var push: ((Value) -> Void)?
        var items: [Value] = []
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("storageExceptions.list") { [unowned self] _, _, update in
                self.push = update
                update(.record(["ready": .bool(true), "items": .list(self.items)]))
                return { self.calls.append("cancel") }
            }
            for name in ["setTimeout", "remove", "add"] {
                libraries.implementAction("storageExceptions." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.asList.map { "[" + $0.map { $0.text }.joined(separator: ",") + "]" } ?? $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + (args[1] == .null ? "nil" : args[1].text) + " " + args[2].text + " " + args[3].text)
                call.send(args[0].text, [])
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menus.append((args[1].asList ?? []).map { item in
                    guard case let .record(r) = item else { return "" }
                    if r["separator"]?.isTruthy == true { return "-" }
                    return (r["id"]?.text ?? "") + ":" + (r["title"]?.text ?? "") + ":" + (r["icon"]?.text ?? "") + (r["destructive"]?.isTruthy == true ? "!" : "")
                })
                if self.reply != .null { call.send(args[0].text, [self.reply]) }
            }
        }
    }

    private func runtime(_ h: Harness, category: String, lazy: Bool = false) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["category": .string(category)], lazy: lazy, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.storage_usage.exceptions"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Edit"))
    }

    func testLargeExceptionListBuildsRowsOnDemand() throws {
        let h = Harness()
        h.items = (0..<2_000).map { peer(String($0), kind: "user", timeout: 86400) }
        let runtime = try runtime(h, category: "privateChats", lazy: true)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(list.rowCount, 2_000)
        XCTAssertTrue(list.children.isEmpty)

        _ = try XCTUnwrap(runtime.realize(list, row: 1_999))
        XCTAssertEqual(texts(runtime, "1999"), ["P1999", "Timer.Days_other"])
        try tap(runtime, "1999")
        XCTAssertEqual(h.menus.count, 1)
        XCTAssertEqual(list.children.count, 1)
    }

    func testKeepPeriodBoundariesMatchLegacy() throws {
        let h = Harness()
        h.items = [peer("1", kind: "user", timeout: 86401), peer("2", kind: "user", timeout: 604801), peer("3", kind: "user", timeout: 2678401)]
        let runtime = try runtime(h, category: "privateChats")
        XCTAssertEqual(texts(runtime, "1").last, "Timer.Weeks_other")
        XCTAssertEqual(texts(runtime, "2").last, "Timer.Months_other")
        XCTAssertEqual(texts(runtime, "3").last, "Timer.Never")
    }

    func testCategoryFilterValuesAndEmptyState() throws {
        let h = Harness()
        h.items = [peer("1", kind: "user", timeout: 86400), peer("2", kind: "channel", timeout: 604800), peer("3", kind: "group", timeout: 2678400), peer("4", kind: "user", timeout: 2147483647), peer("5", kind: "", timeout: 1)]
        let privateChats = try runtime(h, category: "privateChats")
        XCTAssertEqual(ids(privateChats), ["add", "1", "4", "removeAll"])
        XCTAssertEqual(texts(privateChats, "add"), ["StorageExceptions.Add.Private"])
        XCTAssertEqual(texts(privateChats, "1"), ["P1", "Timer.Days_other"])
        XCTAssertEqual(texts(privateChats, "4"), ["P4", "Timer.Never"])
        XCTAssertEqual(texts(privateChats, "removeAll"), ["StorageExceptions.RemoveAll"])
        let channels = try runtime(h, category: "channels")
        XCTAssertEqual(ids(channels), ["add", "2", "removeAll"])
        XCTAssertEqual(texts(channels, "2").last, "Timer.Weeks_other")
        XCTAssertEqual(texts(channels, "add"), ["StorageExceptions.Add.Channel"])
        let groups = try runtime(h, category: "groups")
        XCTAssertEqual(ids(groups), ["add", "3", "removeAll"])
        XCTAssertEqual(texts(groups, "3").last, "Timer.Months_other")
        let stories = try runtime(h, category: "stories")
        XCTAssertEqual(ids(stories), ["add", "1", "4", "removeAll"])
        XCTAssertEqual(texts(stories, "add"), ["StorageExceptions.Title.Stories"], "legacy labels the stories add row with the title")
        h.items = []
        h.push?(.record(["ready": .bool(true), "items": .list([])]))
        XCTAssertEqual(ids(stories), ["add"], "no Remove All without exceptions")
    }

    func testMenuEditingRemoveAllAndAdd() throws {
        let h = Harness()
        h.items = [peer("1", kind: "user", timeout: 86400), peer("2", kind: "channel", timeout: 86400), peer("4", kind: "user", timeout: 2147483647)]
        let runtime = try runtime(h, category: "privateChats")
        try tap(runtime, "add")
        h.reply = .int(604800)
        try tap(runtime, "1")
        XCTAssertEqual(h.menus.first, ["86400:Timer.Days_other:menu_autodelete_1d", "604800:Timer.Weeks_other:menu_autodelete_1w", "2678400:Timer.Months_other:menu_autodelete_1m", "2147483647:Timer.Forever:menu_forever", "-", "0:StorageExceptions.Remove:menu_delete!"])
        h.reply = .int(0)
        XCTAssertTrue(runtime.handle("menu", [.string("4")]))
        XCTAssertTrue(runtime.handle("menu", [.string("add")]))
        XCTAssertEqual(h.menus.count, 2, "only exception rows have the keep menu")
        XCTAssertEqual(barTitle(runtime), "Navigation.Edit")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(barTitle(runtime), "Navigation.Done")
        XCTAssertEqual(elements(runtime, { $0.style.image == "icon.deleteItem" }).count, 2)
        h.reply = .null
        try tap(runtime, "1")
        XCTAssertEqual(h.menus.count, 2, "a tap on a deletable row does nothing")
        XCTAssertTrue(runtime.handle("remove", [.string("4")]))
        try tap(runtime, "removeAll")
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(barTitle(runtime), "Navigation.Edit")
        XCTAssertEqual(elements(runtime, { $0.style.image == "icon.deleteItem" }).count, 0)
        XCTAssertEqual(h.calls, ["add", "setTimeout 1 604800", "remove [4]", "remove [4]", "confirm nil StorageExceptions.RemoveAll.Confirm Alert.Yes", "remove [1,4]"])
    }

    func testPrivateCategoryMatchesLegacyKeysIconsAndOrder() throws {
        let h = Harness()
        h.items = [peer("1", kind: "user", timeout: 86_400), peer("2", kind: "user", timeout: Int(Int32.max))]
        let runtime = try runtime(h, category: "privateChats")
        XCTAssertEqual(elements(runtime, { $0.kind == .text }).map(\.style.text), [
            "StorageUsage.KeepMedia.Header",
            "StorageExceptions.Add.Private",
            "P1",
            "Timer.Days_other",
            "P2",
            "Timer.Never",
            "StorageExceptions.RemoveAll",
        ])
        XCTAssertEqual(elements(runtime, { $0.kind == .image }).map(\.style.image), [
            "icon.proxyAddProxy",
            "peer:1",
            "peer:2",
            "icon.generalDelete",
        ])

        h.items = []
        h.push?(.record(["ready": .bool(true), "items": .list([])]))
        XCTAssertEqual(elements(runtime, { $0.kind == .text }).map(\.style.text), [
            "StorageUsage.KeepMedia.Header",
            "StorageExceptions.Add.Private",
        ])
        XCTAssertEqual(elements(runtime, { $0.kind == .image }).map(\.style.image), [
            "icon.proxyAddProxy",
        ])
    }
}
