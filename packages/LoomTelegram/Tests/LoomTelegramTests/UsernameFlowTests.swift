import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class UsernameFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var list: ((Value) -> Void)?
        var check: ((Value) -> Void)?
        var checked: [String] = []
    }

    private func item(_ name: String, active: Bool, editable: Bool = false) -> Value {
        .record(["id": .string(name), "username": .string(name), "active": .bool(active), "editable": .bool(editable)])
    }

    private func list(_ username: String, _ items: [Value]) -> Value {
        .record(["ready": .bool(true), "username": .string(username), "items": .list(items)])
    }

    private func state(_ state: String, _ name: String, format: String = "", availability: String = "") -> Value {
        .record(["state": .string(state), "username": .string(name), "format": .string(format), "availability": .string(availability)])
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.username.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("usernames.list") { _, _, update in
            calls.list = update
            return { calls.list = nil }
        }
        libraries.implementSource("usernames.check") { args, _, update in
            guard let name = args.first?.asString else {
                update(.record(["state": .string("none")]))
                return {}
            }
            calls.checked.append(name)
            calls.check = update
            update(.record(["state": .string("none"), "username": .string(name), "format": .string(""), "availability": .string("")]))
            return {}
        }
        libraries.implement("usernames.filter") { args in
            var set = CharacterSet.alphanumerics
            set.insert("_")
            return .string((args.first?.text ?? "").trimmingCharacters(in: set.inverted))
        }
        libraries.implementAction("usernames.save") { args, _ in calls.events.append("save \(args[0].text)") }
        libraries.implementAction("usernames.setActive") { args, _ in calls.events.append("setActive \(args[0].text) \(args[1].text)") }
        libraries.implementAction("usernames.reorder") { args, _ in calls.events.append("reorder \((args[0].asList ?? []).map(\.text).joined(separator: ","))") }
        libraries.implementAction("usernames.fragment") { args, _ in calls.events.append("fragment \(args[0].text)") }
        libraries.implementAction("ui.confirm") { args, _ in calls.events.append("confirm \(args[0].text) \(args[1].text) \(args[3].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.events.append("done") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(document.meta["doneEnabled"], .string("canSave"))
        XCTAssertEqual(document.meta["analytics"], .string("settings.account.username"))
        XCTAssertEqual(document.meta["ready"], .string("usernames"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(in element: Element, matching: (Element) -> Bool) -> Element? {
        if matching(element) { return element }
        for child in element.children {
            if let match = find(in: child, matching: matching) { return match }
        }
        return nil
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func walk(_ e: Element) {
            if !e.style.text.isEmpty { out.append(e.style.text) }
            e.children.forEach(walk)
        }
        walk(runtime.root)
        return out
    }

    private func edit(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(find(in: runtime.root) { $0.style.id == "name" })
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func push(_ update: ((Value) -> Void)?, _ value: Value, _ runtime: LoomRuntime) throws {
        try XCTUnwrap(update)(value)
        _ = runtime.flush()
    }

    private func seeded(_ calls: Calls) throws -> LoomRuntime {
        let runtime = try screen(calls)
        try push(calls.list, list("alice_main", [item("alice_main", active: true, editable: true), item("alice", active: true), item("al", active: true), item("old", active: false)]), runtime)
        return runtime
    }

    func testFirstPeerSeedsTheFieldAndLaterOnesOnlyTheList() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        XCTAssertEqual(runtime.value(of: "name"), .string("alice_main"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        XCTAssertEqual(calls.checked, [])
        let shown = texts(runtime)
        XCTAssertEqual(shown.filter { $0.hasPrefix("@") }, ["@alice_main", "@alice", "@al", "@old"])
        XCTAssertTrue(shown.contains("Username.List.Title"))
        XCTAssertTrue(shown.contains("Username.List.Info"))
        XCTAssertTrue(shown.contains("UsernameSettings.ChangeDescription"))
        try push(calls.list, list("other", [item("other", active: true, editable: true)]), runtime)
        XCTAssertEqual(runtime.value(of: "name"), .string("alice_main"))
        XCTAssertEqual(texts(runtime).filter { $0.hasPrefix("@") }, ["@other"])
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
    }

    func testNoUsernamesHidesTheList() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try push(calls.list, list("", []), runtime)
        XCTAssertEqual(runtime.value(of: "name"), .string(""))
        XCTAssertFalse(texts(runtime).contains("Username.List.Title"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
    }

    func testTypingTrimsTheEndsAndChecksTheName() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        try edit(runtime, " @new-name! ")
        XCTAssertEqual(runtime.value(of: "name"), .string("new-name"))
        XCTAssertEqual(calls.checked.last, "new-name")
        try push(calls.check, state("fail", "new-name", format: "invalidCharacters", availability: "invalid"), runtime)
        XCTAssertTrue(texts(runtime).contains("Error.Username.Invalid"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, [])
    }

    func testAvailableNameSavesAndGoesBack() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        try edit(runtime, "new_name")
        try push(calls.check, state("progress", "new_name"), runtime)
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        try push(calls.check, state("success", "new_name", availability: "available"), runtime)
        XCTAssertTrue(texts(runtime).contains("UsernameSettings.available"))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["save new_name", "done"])
    }

    func testTakenAndPurchasableNames() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        try edit(runtime, "taken")
        try push(calls.check, state("fail", "taken", availability: "taken"), runtime)
        XCTAssertTrue(texts(runtime).contains("Error.Username.AlreadyTaken"))
        try edit(runtime, "forsale")
        try push(calls.check, state("fail", "forsale", availability: "purchaseAvailable"), runtime)
        XCTAssertTrue(texts(runtime).contains("Username.UsernamePurchaseAvailable"))
        XCTAssertFalse(texts(runtime).contains("Error.Username.AlreadyTaken"))
        XCTAssertTrue(runtime.handle("link", [.string("fragment.com")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["fragment forsale"])
    }

    func testFormatErrorsAndTheCurrentNameShowNoAvailableText() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        try edit(runtime, "ab")
        try push(calls.check, state("fail", "ab", format: "tooShort", availability: "invalid"), runtime)
        XCTAssertTrue(texts(runtime).contains("Error.Username.MinimumLength"))
        try edit(runtime, "alice_main")
        try push(calls.check, state("success", "alice_main", availability: "available"), runtime)
        XCTAssertFalse(texts(runtime).contains("UsernameSettings.available"))
        XCTAssertFalse(texts(runtime).contains("Error.Username.MinimumLength"))
    }

    func testClearingTheNameRemovesTheUsername() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        try edit(runtime, "")
        try push(calls.check, state("none", ""), runtime)
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["save ", "done"])
    }

    func testToggleAsksThenFlipsTheRowUntilThePeerUpdates() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        XCTAssertTrue(runtime.handle("toggle", [.string("alice_main")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, [])
        XCTAssertTrue(runtime.handle("toggle", [.string("alice")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["confirm toggleConfirmed Username.Deactivate.Title Username.Deactivate.Ok"])
        XCTAssertTrue(runtime.handle("toggleConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "setActive alice false")
        XCTAssertEqual(texts(runtime).filter { $0 == "Username.NotActive" }.count, 2)
        XCTAssertTrue(runtime.handle("toggle", [.string("old")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "confirm toggleConfirmed Username.Activate.Title Username.Activate.Ok")
        try push(calls.list, list("alice_main", [item("alice_main", active: true, editable: true), item("al", active: true), item("alice", active: false), item("old", active: false)]), runtime)
        XCTAssertEqual(runtime.value(of: "pending"), .record([:]))
        XCTAssertEqual(texts(runtime).filter { $0.hasPrefix("@") }, ["@alice_main", "@al", "@alice", "@old"])
    }

    func testReorderSavesEveryNameInTheNewOrder() throws {
        let calls = Calls()
        let runtime = try seeded(calls)
        XCTAssertTrue(runtime.handle("reordered", [.int(0), .int(2)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["reorder alice,al,alice_main,old"])
        XCTAssertEqual(texts(runtime).filter { $0.hasPrefix("@") }, ["@alice", "@al", "@alice_main", "@old"])
        XCTAssertTrue(runtime.handle("reordered", [.int(1), .int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.count, 1)
    }
}
