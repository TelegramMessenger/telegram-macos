import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class WalletRecipientFlowTests: XCTestCase {
    private final class Stubs {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var canDeposit = true
        var gifts = false
    }

    private func peer(_ id: String, _ title: String, resolving: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(title), "status": .string("@" + title.lowercased()), "avatar": .string("peer:" + id), "resolving": .bool(resolving)])
    }

    private func state(resolving: Bool = false, noResults: Bool = false, recipient: Value = .null, peers: [Value] = []) -> Value {
        .record(["resolving": .bool(resolving), "noResults": .bool(noResults), "recipient": recipient, "peers": .list(peers)])
    }

    private func runtime(_ stubs: Stubs, initial: Value? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.recipient.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let first = initial ?? state(peers: (1...7).map { peer(String($0), "Peer\($0)") })
        libraries.implementSource("walletRecipient.state") { _, _, update in
            update(first)
            stubs.update = update
            return {}
        }
        libraries.implement("walletRecipient.filter") { args in
            let text = args[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("ton:") {
                return .record(["text": .string("EQaddr"), "link": .bool(true), "amount": .int(5), "comment": .string("hi")])
            }
            return .record(["text": .string(text), "link": .bool(false)])
        }
        libraries.implement("walletRecipient.invalid") { args in .bool(args[0].text == "bad") }
        libraries.implement("walletRecipient.looksLikeAddress") { args in .bool(args[0].text.hasPrefix("EQ")) }
        libraries.implement("walletRecipient.canMoveToGifts") { _ in .bool(stubs.gifts) }
        libraries.implement("walletRecipient.canDeposit") { _ in .bool(stubs.canDeposit) }
        for name in ["update", "select", "open", "submit", "close", "deposit", "moveToGifts"] {
            libraries.implementAction("walletRecipient." + name) { args, _ in
                stubs.calls.append(([name] + args.map { $0 == .null ? "nil" : $0.text }).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.shake") { args, _ in stubs.calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in stubs.calls.append("done") }
        libraries.implementAction("ui.menu") { args, _ in stubs.calls.append("menu " + args[0].text) }
        libraries.implementAction("ui.pass") { _, _ in stubs.calls.append("pass") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["analytics"], .string("wallet.transfer.recipient"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var found: [String] = []
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { found.append($0.style.id) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    private func type(_ runtime: LoomRuntime, _ text: String) throws {
        XCTAssertTrue(runtime.handle("input", [.string("address"), .string(text)]))
        _ = runtime.flush()
    }

    func testRecentPeersCollapseToFiveAndShowMore() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertEqual(ids(runtime).filter { $0.hasPrefix("peer.") }, ["peer.1", "peer.2", "peer.3", "peer.4", "peer.5"])
        XCTAssertNotNil(element(runtime, "showMore"))
        try tap(runtime, "showMore")
        XCTAssertEqual(ids(runtime).filter { $0.hasPrefix("peer.") }.count, 7)
        XCTAssertNil(element(runtime, "showMore"))
        try tap(runtime, "peer.3")
        XCTAssertEqual(stubs.calls, ["select 3"])
    }

    func testTypingStartsLookupAndContinueOpensResolvedRecipient() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        try type(runtime, "  alice.ton ")
        XCTAssertEqual(runtime.value(of: "query"), .string("alice.ton"))
        XCTAssertEqual(stubs.calls, ["update alice.ton"])
        stubs.update?(state(resolving: true))
        XCTAssertNotNil(element(runtime, "resolving"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.RecipientController.Continue"), "enabled": .bool(false)]))
        XCTAssertTrue(runtime.handle("continue"))
        XCTAssertEqual(stubs.calls.last, "shake address")
        stubs.update?(state(recipient: .record(["title": .string("alice.ton"), "desc": .string("EQab...cdef"), "peer": .null])))
        XCTAssertNil(element(runtime, "resolving"))
        XCTAssertNotNil(element(runtime, "recipient"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.RecipientController.Continue"), "enabled": .bool(true)]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls.last, "submit")
        XCTAssertTrue(runtime.handle("continue"))
        XCTAssertEqual(stubs.calls.last, "open nil nil")
    }

    func testPastedLinkKeepsAmountAndComment() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        try type(runtime, "ton://transfer/EQaddr?amount=5&text=hi")
        XCTAssertEqual(runtime.value(of: "address"), .string("EQaddr"))
        XCTAssertEqual(stubs.calls, ["update EQaddr"])
        stubs.update?(state(recipient: .record(["title": .string("EQad...addr"), "desc": .string(""), "peer": .null])))
        try tap(runtime, "recipient")
        XCTAssertEqual(stubs.calls.last, "open 5 hi")
    }

    func testNoResultsHidesPeersAndInvalidAddressShowsError() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        try type(runtime, "nobody")
        stubs.update?(state(noResults: true))
        XCTAssertNotNil(element(runtime, "noResults"))
        XCTAssertFalse(ids(runtime).contains { $0.hasPrefix("peer.") })
        try type(runtime, "bad")
        XCTAssertTrue(ids(runtime).contains("noResults"))
    }

    func testCloseWaitsForDismissAndMenuNeedsWallet() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(stubs.calls, ["close"])
        XCTAssertTrue(runtime.handle("dismiss"))
        XCTAssertEqual(stubs.calls, ["close", "done"])
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(stubs.calls.last, "menu deposit")
        XCTAssertTrue(runtime.handle("deposit", [.string("deposit")]))
        XCTAssertEqual(stubs.calls.last, "deposit")
        stubs.canDeposit = false
        let count = stubs.calls.count
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(stubs.calls.count, count)
    }

    func testResolvedRecipientEnablesContinueFromTheFirstState() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(recipient: .record(["title": .string("alice.ton"), "desc": .string(""), "peer": .null])))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.RecipientController.Continue"), "enabled": .bool(true)]))
    }

    func testReturnSubmitsWithAndWithoutAddressFocus() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        let returnHandler = try XCTUnwrap(runtime.document.meta["returnKey"]?.asString)
        XCTAssertTrue(runtime.handle(returnHandler))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("address"), .bool(false)]))
        XCTAssertTrue(runtime.handle("submit", [.string("address")]))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("delete"), .string("address"), .bool(false)]))
        XCTAssertEqual(stubs.calls, ["submit", "submit", "submit", "pass"])
    }

    func testMoveToGiftsOnlyWithEmptyQuery() throws {
        let stubs = Stubs()
        stubs.gifts = true
        let runtime = try runtime(stubs, initial: state())
        try tap(runtime, "gifts")
        XCTAssertEqual(stubs.calls, ["moveToGifts"])
        try type(runtime, "a")
        XCTAssertNil(element(runtime, "gifts"))
    }
}
