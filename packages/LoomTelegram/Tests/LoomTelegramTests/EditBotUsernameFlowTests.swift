// Legacy behaviour (EditBotUsernameController, InputDataController), each asserted below:
// 1. peerView(peerId) fills the read-only username row with the first username, or the peer's username without a list (snapshot, fallback).
// 2. The username row is disabled and does nothing on click (snapshot).
// 3. The usernames section and its title/info appear only when the bot has usernames (fallback).
// 4. The info footer's link opens https://fragment.com (fragment link).
// 5. Clicking a username asks verifyAlert_button with the Activate or Deactivate title, info and button (confirmation).
// 6. Confirming calls toggleAddressNameActive(.bot, name, !active) and flips the row's active flag locally, editable username included (confirmation).
// 7. Only the leading run of active usernames can be dragged; a drop saves reorderAddressNames(.bot, every name in the new order) and reorders locally (reordering).
// 8. Done is always enabled and navigates back; legacy's updateAddressName(.bot) fails inside TelegramCore without a request, so Done only closes (done).
// 9. Analytics screen peer_info.bot_usernames (meta).
// Loom addition: a failed activate or reorder restores the previous rows unless the peer view changed meanwhile (mutation failure).
import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditBotUsernameFlowTests: XCTestCase {
    private final class Stub {
        enum Call: Equatable {
            case confirm([Value])
            case setActive([Value])
            case reorder([Value])
            case link(Value)
            case done
        }

        var update: ((Value) -> Void)?
        var calls: [Call] = []
    }

    private let primary: Value = ["id": "primary_bot", "username": "primary_bot", "active": true, "editable": true]
    private let second: Value = ["id": "second_bot", "username": "second_bot", "active": true, "editable": false]
    private let inactive: Value = ["id": "inactive_bot", "username": "inactive_bot", "active": false, "editable": false]

    private func screen(_ stub: Stub, items: [Value]? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.editbotusername.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("usernames.list") { _, _, update in
            stub.update = update
            if let items {
                update(["ready": true, "username": "fallback_bot", "items": .list(items)])
            }
            return { stub.update = nil }
        }
        libraries.implementAction("usernames.setActive") { args, _ in stub.calls.append(.setActive(args)) }
        libraries.implementAction("usernames.reorder") { args, _ in stub.calls.append(.reorder(args)) }
        libraries.implementAction("navigate.link") { args, _ in stub.calls.append(.link(args[0])) }
        libraries.implementAction("ui.confirm") { args, _ in stub.calls.append(.confirm(args)) }
        libraries.implementAction("ui.done") { _, _ in stub.calls.append(.done) }

        let compiled = try LoomCompiler.compile(String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertEqual(document.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.bot_usernames"))
        let environment = DefaultEnvironment(strings: ["BotUsername.Info": "Find additional usernames on [Fragment]()."])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap(elements)
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id })
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    func testSnapshotShowsReadOnlyFirstUsernameAndOrderedStatuses() throws {
        let stub = Stub()
        let runtime = try screen(stub, items: [primary, second, inactive])
        let rows = elements(runtime.root)
        let username = try XCTUnwrap(rows.first { $0.style.id == "username" })
        XCTAssertTrue(elements(username).contains { $0.style.text == "primary_bot" })
        XCTAssertEqual(rows.filter { $0.style.id.hasPrefix("external_") }.map { $0.style.id }, ["external_primary_bot", "external_second_bot", "external_inactive_bot"])
        XCTAssertEqual(rows.filter { $0.style.text == "Username.Active" }.count, 2)
        XCTAssertEqual(rows.filter { $0.style.text == "Username.NotActive" }.count, 1)
        XCTAssertTrue(username.style.disabled)
        runtime.perform(action: try XCTUnwrap(username.style.onTap), on: username)
        XCTAssertTrue(stub.calls.isEmpty)
    }

    func testLoadingAndFallbackWithoutAList() throws {
        let stub = Stub()
        let runtime = try screen(stub)
        XCTAssertTrue(elements(runtime.root).allSatisfy { $0.style.id != "username" })
        try XCTUnwrap(stub.update)(["ready": true, "username": "fallback_bot", "items": []])
        _ = runtime.flush()
        let rows = elements(runtime.root)
        XCTAssertTrue(rows.contains { $0.style.text == "fallback_bot" })
        XCTAssertFalse(rows.contains { $0.style.text == "BotUsername.List.Title" })
    }

    func testFragmentLinkAndDoneRouteThroughExistingCapabilities() throws {
        let stub = Stub()
        let runtime = try screen(stub, items: [])
        let footer = try XCTUnwrap(elements(runtime.root).first { $0.style.text.contains("[Fragment]()") })
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [""])
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(stub.calls, [.link("https://fragment.com"), .done])

        let loading = Stub()
        let loadingRuntime = try screen(loading)
        XCTAssertTrue(loadingRuntime.handle("done"))
        XCTAssertEqual(loading.calls, [.done])
    }

    func testConfirmationChangesActiveFlagIncludingEditableUsername() throws {
        let stub = Stub()
        let runtime = try screen(stub, items: [primary, second, inactive])
        try tap("external_primary_bot", in: runtime)
        XCTAssertEqual(stub.calls, [.confirm(["toggleConfirmed", "BotUsername.Deactivate.Title", "BotUsername.Deactivate.Info", "BotUsername.Deactivate.Ok"])])
        XCTAssertEqual(runtime.value(of: "items"), .list([primary, second, inactive]))

        try tap("external_inactive_bot", in: runtime)
        XCTAssertEqual(stub.calls.last, .confirm(["toggleConfirmed", "BotUsername.Activate.Title", "BotUsername.Activate.Info", "BotUsername.Activate.Ok"]))
        XCTAssertTrue(runtime.handle("toggleConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(stub.calls.last, .setActive(["inactive_bot", true]))
        let activated: Value = ["id": "inactive_bot", "username": "inactive_bot", "active": true, "editable": false]
        XCTAssertEqual(runtime.value(of: "items"), .list([primary, second, activated]))

        try tap("external_primary_bot", in: runtime)
        XCTAssertTrue(runtime.handle("toggleConfirmed"))
        _ = runtime.flush()
        XCTAssertEqual(stub.calls.last, .setActive(["primary_bot", false]))
        let deactivated: Value = ["id": "primary_bot", "username": "primary_bot", "active": false, "editable": true]
        XCTAssertEqual(runtime.value(of: "items"), .list([deactivated, second, activated]))
    }

    func testReorderingIsLimitedToLeadingActiveRowsAndSavesFullOrder() throws {
        let stub = Stub()
        let runtime = try screen(stub, items: [primary, second, inactive])
        let loops = elements(runtime.root).filter { $0.kind == .forEach }
        XCTAssertEqual(loops.map { $0.style.onMove != nil }, [true, false])
        let activeLoop = try XCTUnwrap(loops.first)
        XCTAssertFalse(runtime.moveRow(activeLoop, from: 0, to: 2))
        runtime.perform(action: try XCTUnwrap(activeLoop.style.onMove), on: activeLoop, arguments: [0, 1])
        _ = runtime.flush()
        XCTAssertEqual(stub.calls, [.reorder([["second_bot", "primary_bot", "inactive_bot"]])])
        XCTAssertEqual(runtime.value(of: "items"), .list([second, primary, inactive]))

        for (from, to) in [(0, 0), (0, 2), (2, 0), (-1, 0)] {
            XCTAssertTrue(runtime.handle("reordered", [.int(from), .int(to)]))
        }
        XCTAssertEqual(stub.calls.count, 1)
    }

    func testMutationFailureRestoresRowsUnlessThePeerViewHasUpdated() throws {
        let stub = Stub()
        let runtime = try screen(stub, items: [primary, second, inactive])
        XCTAssertTrue(runtime.handle("reordered", [0, 1]))
        XCTAssertTrue(runtime.handle("usernamesMutationFailed", [.list([second, primary, inactive]), .list([primary, second, inactive])]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "items"), .list([primary, second, inactive]))

        try XCTUnwrap(stub.update)(["ready": true, "username": "fallback_bot", "items": .list([second, inactive])])
        XCTAssertTrue(runtime.handle("usernamesMutationFailed", [.list([second, primary, inactive]), .list([primary, second, inactive])]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "items"), .list([second, inactive]))
    }
}
