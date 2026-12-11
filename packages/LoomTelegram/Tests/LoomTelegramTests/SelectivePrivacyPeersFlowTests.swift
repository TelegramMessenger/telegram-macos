// Legacy behaviour (SelectivePrivacySettingsPeersController, EditableViewController), each asserted below or in the Swift library:
// 1. The title is the setting's Always/Never title (host); analytics settings.privacy.exceptions, or the fee exceptions screen when opened from paid messages (host meta); app trust.
// 2. An accent Add Users or Groups card opens the picker; the picked set replaces the list (SelectivePrivacyPeersLoomLibrary.merged).
// 3. The exceptions card shows only with exceptions, 44 pt rows with 30 pt avatars and the members count of groups.
// 4. Edit/Done on the bar toggles editing; editing rows show the delete button, which removes that exception, and a tap opens nothing.
// 5. Outside editing a tap opens the chat's info, a right click offers a destructive Delete.
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SelectivePrivacyPeersFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.privacy.exceptions.loom"), encoding: .utf8)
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
        guard case let .record(bar)? = runtime.value(of: "bar")?.asList?.first else { return nil }
        return bar["title"]?.text
    }

    private func peer(_ id: String, count: Int? = nil) -> Value {
        .record(["id": .string(id), "title": .string("P" + id), "avatar": .string("peer:" + id), "participantCount": count.map(Value.int) ?? .null])
    }

    private final class Harness {
        var calls: [String] = []
        var menus: [[String]] = []
        var reply = false
        var push: ((Value) -> Void)?
        var items: [Value] = []
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("privacyExceptions.list") { [unowned self] _, _, update in
                self.push = update
                update(.record(["ready": .bool(true), "items": .list(self.items)]))
                return { self.calls.append("cancel") }
            }
            for name in ["remove", "add", "open"] {
                libraries.implementAction("privacyExceptions." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                let items = args[1].asList ?? []
                self.menus.append(items.map { item in
                    guard case let .record(r) = item else { return "" }
                    return (r["id"]?.text ?? "") + ":" + (r["title"]?.text ?? "") + ":" + (r["icon"]?.text ?? "") + (r["destructive"]?.isTruthy == true ? "!" : "")
                })
                if self.reply, case let .record(r)? = items.first, let id = r["id"] { call.send(args[0].text, [id]) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let environment = DefaultEnvironment(strings: ["PrivacySettings.GroupMembersCount_other": "%d members"])
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: [:], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.privacy.exceptions"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertEqual(doc.meta["barButtons"], .string("bar"))
        XCTAssertNil(doc.meta["done"])
    }

    func testRowsAndEmptyState() throws {
        let h = Harness()
        h.items = [peer("1"), peer("2", count: 12_345)]
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["add", "1", "2"])
        XCTAssertEqual(texts(runtime, "add"), ["PrivacySettings.PeerSelect.AddUserOrGroup"])
        XCTAssertEqual(texts(runtime, "1"), ["P1"])
        XCTAssertEqual(texts(runtime, "2"), ["P2", "12 345 members"])
        h.push?(.record(["ready": .bool(true), "items": .list([])]))
        XCTAssertEqual(ids(runtime), ["add"])
    }

    func testAddOpenMenuAndEditing() throws {
        let h = Harness()
        h.items = [peer("1"), peer("2")]
        let runtime = try runtime(h)
        try tap(runtime, "add")
        try tap(runtime, "1")
        h.reply = true
        XCTAssertTrue(runtime.handle("menu", [.string("2")]))
        XCTAssertEqual(h.menus, [["2:Confirm.Delete:menu_delete!"]])
        XCTAssertEqual(barTitle(runtime), "Navigation.Edit")
        XCTAssertFalse(runtime.handle("done"))
        XCTAssertFalse(runtime.value(of: "editing")?.isTruthy ?? true)
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        XCTAssertEqual(barTitle(runtime), "Navigation.Done")
        XCTAssertEqual(elements(runtime, { $0.style.image == "icon.deleteItem" }).count, 2)
        try tap(runtime, "1")
        XCTAssertTrue(runtime.handle("remove", [.string("1")]))
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        XCTAssertEqual(barTitle(runtime), "Navigation.Edit")
        XCTAssertEqual(elements(runtime, { $0.style.image == "icon.deleteItem" }).count, 0)
        XCTAssertEqual(h.calls, ["add", "open 1", "remove 2", "remove 1"])
    }
}
