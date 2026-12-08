import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class PasskeysFlowTests: XCTestCase {
    private final class Calls {
        var limit: Int?
        var limitsRead = 0
        var creations: [Int: (Value) -> Void] = [:]
        var deletions: [Value] = []
        var deleteReply: ((Value) -> Void)?
        var cancelledCreations: [Int] = []
        var cancelledDeletions: [Value] = []
        var menus: [[Value]] = []
        var confirmations: [[Value]] = []
        var alerts: [String] = []
        var results: [Value] = []
    }

    private func passkey(_ id: String, name: String = "MacBook Pro", emojiId: Int? = nil) -> Value {
        .record(["id": .string(id), "name": .string(name), "date": .string("Oct 27, 2024 at 3:00 PM"), "emojiId": emojiId.map(Value.int) ?? .null])
    }

    private func screen(_ calls: Calls, items: [Value] = []) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = "PasskeysUI/Sources/PasskeysUI/Loom/settings.privacy.passkeys.loom"
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("passkeys.initial") { _, _, update in
            update(.list(items))
            return {}
        }
        libraries.implement("passkeys.limit") { _ in
            calls.limitsRead += 1
            return calls.limit.map(Value.int) ?? .null
        }
        libraries.implementSource("passkeys.create") { args, _, update in
            guard let attempt = args.first?.asInt, attempt > 0 else { return {} }
            calls.creations[attempt] = update
            return { calls.cancelledCreations.append(attempt) }
        }
        libraries.implementSource("passkeys.delete") { args, _, update in
            guard let request = args.first, request != .null else { return {} }
            calls.deletions.append(request)
            calls.deleteReply = update
            return { calls.cancelledDeletions.append(request) }
        }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["button"], .string("Passkeys.CreatePasskey"))
        XCTAssertEqual(document.meta["buttonEnabled"], .string("createEnabled"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching match: (Element) -> Bool) -> [Element] {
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

    private func openDeleteMenu(_ runtime: LoomRuntime, id: String) throws {
        let row = try XCTUnwrap(elements(runtime) { $0.style.id == id }.first)
        XCTAssertNil(row.style.onTap)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
    }

    private func primary(_ runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
    }

    private func creation(_ attempt: Int, _ status: String, passkey: Value = .null) -> Value {
        .record(["attempt": .int(attempt), "status": .string(status), "passkey": passkey])
    }

    func testCreationSwitchesFromEmptyToPopulatedAndReplacesAnExistingID() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(elements(runtime) { $0.kind == .media }.first?.style.height, 100)
        XCTAssertTrue(elements(runtime) { $0.style.background == .token("card") }.isEmpty)
        primary(runtime)
        primary(runtime)
        XCTAssertEqual(calls.creations.keys.sorted(), [1])
        XCTAssertEqual(runtime.value(of: "createEnabled"), .bool(false))

        let original = passkey("mac", emojiId: 123)
        calls.creations[1]?(creation(1, "created", passkey: original))
        let media = elements(runtime) { $0.kind == .media }
        XCTAssertEqual(media.map { $0.style.image }, ["lottie:keychain", "emoji:123"])
        XCTAssertEqual(media.map { $0.style.height }, [80, 30])
        XCTAssertEqual(elements(runtime) { $0.style.background == .token("card") }.count, 1)
        XCTAssertEqual(runtime.value(of: "items"), .list([original]))
        XCTAssertEqual(runtime.value(of: "createEnabled"), .bool(true))

        primary(runtime)
        let updated = passkey("mac", name: "MacBook Air")
        calls.creations[2]?(creation(2, "created", passkey: updated))
        XCTAssertEqual(runtime.value(of: "items"), .list([updated]))
        XCTAssertTrue(calls.alerts.isEmpty)
    }

    func testLimitUsesCurrentConfigurationAndCountsExistingPasskeys() throws {
        let calls = Calls()
        let runtime = try screen(calls, items: [passkey("mac"), passkey("phone")])
        calls.limit = 1
        primary(runtime)
        XCTAssertEqual(calls.limitsRead, 1)
        XCTAssertEqual(calls.alerts, ["Passkeys.MaxLimitReached"])
        XCTAssertTrue(calls.creations.isEmpty)
        XCTAssertEqual(runtime.value(of: "createEnabled"), .bool(true))

        calls.limit = 3
        primary(runtime)
        XCTAssertEqual(calls.limitsRead, 2)
        XCTAssertEqual(calls.creations.keys.sorted(), [1])
    }

    func testCancellationAndRepeatedFailuresAllowAnotherAttempt() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        primary(runtime)
        calls.creations[1]?(creation(1, "cancelled"))
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertEqual(runtime.value(of: "createEnabled"), .bool(true))

        for attempt in 2...3 {
            primary(runtime)
            calls.creations[attempt]?(creation(attempt, "failed"))
            XCTAssertEqual(runtime.value(of: "createEnabled"), .bool(true))
        }
        XCTAssertEqual(calls.alerts, ["UnknownError", "UnknownError"])
        XCTAssertEqual(runtime.value(of: "items"), .list([]))
    }

    func testContextMenuConfirmsDeletionAndCanRetryAfterFailureOrCancellation() throws {
        let calls = Calls()
        let runtime = try screen(calls, items: [passkey("mac")])
        try openDeleteMenu(runtime, id: "mac")
        XCTAssertEqual(calls.menus, [[.string("deletePicked"), .list([
            .record(["title": .string("Passkeys.Delete"), "id": .string("mac"), "destructive": .bool(true), "icon": .string("menu_delete")]),
        ])]])
        XCTAssertTrue(runtime.handle("deletePicked", [.string("missing")]))
        XCTAssertTrue(calls.confirmations.isEmpty)
        XCTAssertTrue(runtime.handle("deletePicked", [.string("mac")]))
        XCTAssertEqual(calls.confirmations, [[.string("deleteConfirmed"), .string("Passkeys.DeleteTitle"), .string("Passkeys.DeleteConfirmation"), .string("Passkeys.Delete"), .bool(false), .string("Modal.Cancel")]])
        XCTAssertTrue(calls.deletions.isEmpty)

        for (index, status) in ["failed", "cancelled", "deleted"].enumerated() {
            XCTAssertTrue(runtime.handle("deletePicked", [.string("mac")]))
            XCTAssertTrue(runtime.handle("deleteConfirmed"))
            _ = runtime.flush()
            let request = Value.record(["id": .string("mac"), "attempt": .int(index + 1)])
            XCTAssertEqual(calls.deletions.last, request)
            calls.deleteReply?(.record(["request": request, "status": .string(status)]))
        }
        XCTAssertEqual(calls.deletions.count, 3)
        XCTAssertEqual(calls.alerts, ["UnknownError"])
        XCTAssertEqual(runtime.value(of: "items"), .list([]))
        XCTAssertEqual(elements(runtime) { $0.kind == .media }.first?.style.height, 100)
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
        let request = try XCTUnwrap(calls.deletions.last)

        XCTAssertTrue(runtime.handle("close"))
        _ = runtime.flush()
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(calls.cancelledCreations, [1])
        XCTAssertEqual(calls.cancelledDeletions, [request])
        calls.creations[1]?(creation(1, "created", passkey: passkey("late")))
        calls.deleteReply?(.record(["request": request, "status": .string("failed")]))
        XCTAssertEqual(runtime.value(of: "items"), .list([mac]))
        XCTAssertTrue(calls.alerts.isEmpty)
    }
}
