import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GiftTransferFlowTests: XCTestCase {
    private final class Stubs {
        var calls: [String] = []
        var updateSearch: ((Value) -> Void)?
        var updateTime: ((Value) -> Void)?
        var cancelledQueries: [String] = []
    }

    private func peer(_ id: String, _ title: String, status: String = "", birthday: Bool = false, frequent: Bool = false) -> Value {
        .record([
            "id": .string(id), "title": .string(title), "avatar": .string("peer:" + id),
            "presence": .string(status), "accent": false, "address": "",
            "birthday": .bool(birthday), "frequent": .bool(frequent), "initial": .string(String(title.prefix(1)).uppercased()),
        ])
    }

    private func search(_ query: String, searching: Bool = false, peers: [Value] = []) -> Value {
        .record(["query": .string(query), "complete": .bool(!searching), "peers": .list(peers)])
    }

    private func runtime(_ stubs: Stubs, unlockAt: Int? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift.transfer.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let alice = peer("1", "Alice", status: "online", birthday: true, frequent: true)
        libraries.implementSource("giftTransfer.recipients") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "frequent": .list([alice, self.peer("2", "Bob", frequent: true)]),
                "contacts": .list([alice, self.peer("2", "Bob", frequent: true), self.peer("3", "Carol")]),
            ]))
            return {}
        }
        libraries.implementSource("giftTransfer.destination") { _, _, update in
            update(unlockAt.map { .record(["title": .string("Send via Blockchain"), "icon": .string("fixture:ton"), "unlockAt": .int($0)]) } ?? .null)
            return {}
        }
        libraries.implementSource("giftTransfer.search") { args, _, update in
            let query = args[0].text
            update(self.search(query, searching: !query.isEmpty))
            stubs.updateSearch = update
            return { stubs.cancelledQueries.append(query) }
        }
        libraries.implementSource("time.now") { args, _, update in
            if args[1].isTruthy {
                update(.int(100_000))
                stubs.updateTime = update
            }
            return {}
        }
        libraries.implementAction("giftTransfer.select") { args, _ in stubs.calls.append("select " + args[0].text) }
        libraries.implementAction("giftTransfer.openDestination") { _, _ in stubs.calls.append("open destination") }
        libraries.implementAction("ui.info") { args, _ in stubs.calls.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.isEmpty ? "done" : "unexpected result") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.transfer.recipient"))
        XCTAssertEqual(document.meta["ready"], .string("recipients"))
        let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, matching: { $0.style.id == id }).first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    func testSectionsAndRecipientSelection() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertNil(element(runtime, "blockchain"))
        XCTAssertEqual(elements(runtime, matching: { ["birthday.1", "frequent.1", "frequent.2", "contact.3"].contains($0.style.id) }).map(\.style.id),
                       ["birthday.1", "frequent.1", "frequent.2", "contact.3"])
        try tap(runtime, "birthday.1")
        try tap(runtime, "frequent.2")
        XCTAssertEqual(stubs.calls, ["select 1"])
        XCTAssertEqual(runtime.value(of: "confirming"), .bool(true))
        XCTAssertTrue(runtime.handle("reappear"))
        try tap(runtime, "contact.3")
        XCTAssertTrue(runtime.handle("transferAccepted"))
        XCTAssertEqual(stubs.calls, ["select 1", "select 3", "done"])
    }

    func testUnavailableRecipientAllowsAnotherSelection() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        try tap(runtime, "frequent.2")
        XCTAssertTrue(runtime.handle("recipientUnavailable"))
        XCTAssertEqual(runtime.value(of: "confirming"), .bool(false))
        try tap(runtime, "contact.3")
        XCTAssertEqual(stubs.calls, ["select 2", "select 3"])
    }

    func testSearchReplacesSectionsAndIgnoresCancelledResults() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, unlockAt: 500_000)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "search")).kind, .searchField)
        runtime.set("query", .string("alice"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "query"), .string("alice"))
        XCTAssertNil(element(runtime, "blockchain"))
        XCTAssertNil(element(runtime, "empty"))
        let previous = try XCTUnwrap(stubs.updateSearch)
        previous(search("alice", searching: true, peers: [peer("1", "Alice")]))
        XCTAssertNotNil(element(runtime, "search.1"))
        try tap(runtime, "search.1")
        XCTAssertEqual(stubs.calls, ["select 1"])
        XCTAssertTrue(runtime.handle("reappear"))

        runtime.set("query", .string("none"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.cancelledQueries, ["", "alice"])
        previous(search("alice", peers: [peer("1", "Alice")]))
        XCTAssertNil(element(runtime, "search.1"))
        XCTAssertNil(element(runtime, "empty"))
        stubs.updateSearch?(search("none"))
        XCTAssertNotNil(element(runtime, "empty"))

        runtime.set("query", .string(""))
        _ = runtime.flush()
        XCTAssertNotNil(element(runtime, "frequent.2"))
        XCTAssertNotNil(element(runtime, "blockchain"))
        XCTAssertNil(element(runtime, "empty"))
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
    }

    func testBlockchainBecomesAvailableAtTheUnlockTimestamp() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, unlockAt: 186_401)
        XCTAssertTrue(elements(runtime, matching: { $0.kind == .text }).map(\.style.text).contains("Gift.Transfer.SendUnlocks"))
        try tap(runtime, "blockchain")
        XCTAssertEqual(stubs.calls, ["Gift.Transfer.UnlockPending.Title\n\nGift.Transfer.UnlockPending.Text"])

        stubs.updateTime?(.int(186_401))
        try tap(runtime, "blockchain")
        XCTAssertEqual(stubs.calls.last, "open destination")
        XCTAssertFalse(elements(runtime, matching: { $0.kind == .text }).map(\.style.text).contains("Gift.Transfer.SendUnlocks"))
        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertEqual(stubs.calls.last, "done")
    }
}
