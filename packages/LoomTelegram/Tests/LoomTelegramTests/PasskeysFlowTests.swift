import LoomCore
import LoomTelegram
import XCTest

final class PasskeysFlowTests: XCTestCase {
    private final class Calls {
        var limitUpdate: ((Value) -> Void)?
        var limit: Int? { didSet { limitUpdate?(limit.map(Value.int) ?? .null) } }
        var limitKeys: [String] = []
        var creations: [Int: (Value) -> Void] = [:]
        var deletions: [String] = []
        var deleteReply: ((Value) -> Void)?
        var deleteFailure: ((Value) -> Void)?
        var cancelledCreations: [Int] = []
        var cancelledDeletions = 0
        var menus: [[Value]] = []
        var confirmations: [[Value]] = []
        var alerts: [String] = []
        var results: [Value] = []
    }

    private func passkey(_ id: String, name: String = "MacBook Pro", emojiId: Int? = nil) -> Value {
        .record(["id": .string(id), "name": .string(name), "date": .string("Oct 27, 2024 at 3:00 PM"), "emojiId": emojiId.map(Value.int) ?? .null])
    }

    private func screen(_ calls: Calls, items: [Value] = []) throws -> LoomRustSession {
        let file = featureLoomFile("SettingsUI/Sources/SettingsUI/Loom/settings.privacy.passkeys.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("passkeys.initial") { _, _, update in
            update(.list(items))
            return {}
        }
        libraries.implementSource("account.config") { args, _, update in
            calls.limitKeys.append(args[0].text)
            calls.limitUpdate = update
            update(calls.limit.map(Value.int) ?? .null)
            return {}
        }
        libraries.implementSource("passkeys.create") { args, _, update in
            guard let attempt = args.first?.asInt, attempt > 0 else { return {} }
            calls.creations[attempt] = update
            return { calls.cancelledCreations.append(attempt) }
        }
        libraries.implementAsync("passkeys.delete") { args, call in
            calls.deletions.append(args[0].text)
            calls.deleteReply = { call.reply($0) }
            calls.deleteFailure = { call.fail($0) }
            call.onCancel { calls.cancelledDeletions += 1 }
        }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(document.meta["button"], .string("Passkeys.CreatePasskey"))
        XCTAssertEqual(document.meta["buttonEnabled"], .string("createEnabled"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRustSession, matching match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var found: [Element] = []
        func visit(_ element: Element) {
            if match(element) { found.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return found
    }

    private func openDeleteMenu(_ runtime: LoomRustSession, id: String) throws {
        let row = try XCTUnwrap(elements(runtime) { $0.style.id == id }.first)
        XCTAssertNil(row.style.onTap)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
    }

    private func primary(_ runtime: LoomRustSession) {
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
    }

    private func settle(_ runtime: LoomRustSession, _ deliver: () -> Void) {
        let delivered = XCTestExpectation(description: "Delete settled")
        deliver()
        DispatchQueue.main.async { delivered.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        _ = runtime.flush()
    }

    private func creation(_ attempt: Int, _ status: String, passkey: Value = .null) -> Value {
        .record(["attempt": .int(attempt), "status": .string(status), "passkey": passkey])
    }

    func testClosingCancelsBothSourcesAndIgnoresLateResults() throws {
        let calls = Calls()
        let mac = passkey("mac")
        let runtime = try screen(calls, items: [mac])
        primary(runtime)
        try openDeleteMenu(runtime, id: "mac")
        XCTAssertTrue(runtime.handle("deletePicked", [.string("mac")]))
        XCTAssertTrue(runtime.handle("deleteConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(calls.deletions, ["mac"])

        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(calls.cancelledCreations, [1])
        XCTAssertEqual(calls.cancelledDeletions, 0)
        runtime.cancelPendingAwaits()
        XCTAssertEqual(calls.cancelledDeletions, 1)
        calls.creations[1]?(creation(1, "created", passkey: passkey("late")))
        settle(runtime) { calls.deleteReply?(.bool(true)) }
        XCTAssertEqual(runtime.value(of: "items"), .list([mac]))
        XCTAssertTrue(calls.alerts.isEmpty)
    }
}
