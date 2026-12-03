import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class Star_AuctionAcquiredFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the title: Star.Auction.Acquired.ItemsBought_other with the count of all acquired gifts (before the hidden-chats filter)",
        "one table per gift whose recipient passes the hidden-chats filter: the gift emoji with Star.Auction.Acquired.GiftNumber (title, place x round x gifts per round, round)",
        "the recipient row: 20 pt avatar and the compact title as a link; clicking it closes the window's modals and opens the recipient's profile",
        "the date row (full date) and the accepted bid row (star icon, amount with separators, TOP place badge)",
        "the OK button, Return and the close button close the modal",
        "analytics screen gifts.auction.acquired",
    ]

    private final class Stubs {
        var calls: [String] = []
    }

    private func item(_ round: Int, peer: String) -> Value {
        .record(["id": .string("\(round)"), "title": .string("Calendar"), "number": .string("\(round * round * 50)"), "round": .string("\(round)"),
                 "peerId": .string(peer), "peerTitle": .string("Alice"), "avatar": .string("peer:" + peer), "date": .string("1 Jan"),
                 "amount": .string("12,500"), "place": .int(round)])
    }

    private func runtime(_ stubs: Stubs, items: [Value], total: Int) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.auction.acquired.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("auctionAcquired.openPeer") { args, _ in stubs.calls.append("openPeer " + args[0].text) }
        libraries.implementAction("ui.closeModals") { args, _ in stubs.calls.append("closeModals \(args.first?.isTruthy == true)") }
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.isEmpty ? "done" : "unexpected result") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("gifts.auction.acquired"))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.OK"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["titleState"], .string("heading"))
        let runtime = LoomRuntime(document: document, initialState: ["items": .list(items), "total": .int(total), "leftWidth": .double(100)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var found: [Element] = []
        runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, matching: { $0.style.id == id }).first
    }

    func testTablesTitleAndPeerLink() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, items: [item(1, peer: "7"), item(2, peer: "8")], total: 3)
        XCTAssertEqual(runtime.value(of: "heading")?.asString, "Star.Auction.Acquired.ItemsBought_other")
        XCTAssertEqual(runtime.value(of: "total"), .int(3))
        XCTAssertEqual(elements(runtime, matching: { $0.style.id.hasPrefix("table.") }).map(\.style.id), ["table.1", "table.2"])
        for id in ["round.1", "recipient.1", "date.1", "bid.1", "peer.2"] {
            XCTAssertNotNil(element(runtime, id), id)
        }
        let texts = elements(runtime, matching: { !$0.style.text.isEmpty }).map(\.style.text)
        XCTAssertTrue(texts.contains("1 Jan"))
        XCTAssertTrue(texts.contains("12,500"))
        XCTAssertTrue(texts.contains { $0.contains("Star.Auction.Acquired.TopRank") })
        let peer = try XCTUnwrap(element(runtime, "peer.2"))
        runtime.perform(action: try XCTUnwrap(peer.style.onLink), on: peer, arguments: [.string("8")])
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["closeModals true", "openPeer 8"])
    }

    func testOkReturnAndCloseFinish() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, items: [item(1, peer: "7")], total: 1)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("closeButton"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["done", "done"])
    }

    func testEmptyListAfterFilterKeepsTitle() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, items: [], total: 2)
        XCTAssertTrue(elements(runtime, matching: { $0.style.id.hasPrefix("table.") }).isEmpty)
        XCTAssertEqual(runtime.value(of: "heading")?.asString, "Star.Auction.Acquired.ItemsBought_other")
    }
}
