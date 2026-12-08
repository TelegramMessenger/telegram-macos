import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (Star_AuctionListController):
// - one card per active auction whose next round hasn't started: gift sticker, "Round X of Y", the bid line (outbid in red or ranked #place) and the Raise Bid button with the countdown to the next round
// - the countdown follows the engine clock (time.now every 0.1 s) and an auction leaves the list when its round ends
// - the modal closes itself when no auction is left
// - Raise Bid loads the auction context with a progress modal and opens the bid sheet for the bid recipient (or shows "Auction doesn't exist"), and closes the list
// - close button in the header, title "%d Active Auctions" from the host, analytics gifts.auction.list
final class StarAuctionListFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.auction.list.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        runtime.realizeFixtureRows()
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private let start = 1_000.0

    private func item(_ id: String, round: Int, remaining: Int, outbid: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string("Gift " + id), "sticker": .string("sticker:" + id), "round": .int(round), "totalRounds": .int(10), "amountText": .string("1,500"), "place": .int(3), "outbid": .bool(outbid), "date": .int(1_000 + remaining)])
    }

    private func state(_ items: [Value], timeDifference: Double = 0) -> Value {
        .record(["ready": .bool(true), "timeDifference": .double(timeDifference), "items": .list(items)])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void, (Double) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var clock: ((Value) -> Void)?
        var clockArguments: [Value] = []
        libraries.implementSource("time.now") { args, _, update in
            clockArguments = args
            clock = update
            update(.double(self.start))
            return {}
        }
        libraries.implementSource("auctionList.state") { _, _, update in
            push = update
            return {}
        }
        libraries.implement("auctionList.countdown") { args in .string("0:" + args[0].text) }
        libraries.implementAction("auctionList.open") { args, _ in calls("open:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls("done") }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "auctionList needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["closeButton"]?.isTruthy, true)
        XCTAssertNil(doc.meta["button"])
        XCTAssertEqual(doc.meta["analytics"]?.asString, "gifts.auction.list")
        let environment = DefaultEnvironment(strings: [
            "Star.Auction.ActiveList.RoundOf": "Round %1$d of %2$d",
            "Star.Auction.ActiveList.RaiseBid": "Raise Bid",
            "Star.Auction.ActiveList.Ranked": "Your bid of **%@** is ranked **#%d**",
            "Star.Auction.ActiveList.Outbid": "Your bid of **%@** was outbid",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(clockArguments, [.int(100)], "the list counts down in tenths of a second")
        return (runtime, { push?($0); _ = runtime.flush() }, { clock?(.double($0)); _ = runtime.flush() })
    }

    private func handle(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        _ = runtime.handle(name, args)
        _ = runtime.flush()
    }

    func testRowsShowRoundBidAndCountdown() throws {
        var calls: [String] = []
        let (runtime, push, _) = try make { calls.append($0) }
        XCTAssertEqual(calls, [], "nothing closes before the first state")
        push(state([item("1", round: 2, remaining: 45), item("2", round: 7, remaining: 9, outbid: true)]))
        let all = texts(runtime)
        XCTAssertTrue(all.contains("Round 2 of 10"))
        XCTAssertTrue(all.contains("Round 7 of 10"))
        XCTAssertTrue(all.contains("Your bid of 🤡  1,500 is ranked #3"))
        XCTAssertTrue(all.contains("Your bid of 🤡  1,500 was outbid"))
        XCTAssertTrue(all.contains { $0.hasSuffix("Raise Bid 0:45") }, "\(all)")
        XCTAssertEqual(find(runtime) { $0.style.image.hasPrefix("sticker:") }.map { $0.style.image }, ["sticker:1", "sticker:2"])
        XCTAssertEqual(calls, [])
    }

    func testCountdownFollowsTheClockAndEndedAuctionsLeave() throws {
        var calls: [String] = []
        let (runtime, push, clock) = try make { calls.append($0) }
        push(state([item("1", round: 2, remaining: 45), item("2", round: 7, remaining: 2)]))
        clock(start + 1)
        XCTAssertTrue(texts(runtime).contains { $0.hasSuffix("Raise Bid 0:44") })
        XCTAssertTrue(texts(runtime).contains("Round 7 of 10"))
        clock(start + 2)
        XCTAssertFalse(texts(runtime).contains("Round 7 of 10"))
        XCTAssertTrue(texts(runtime).contains("Round 2 of 10"))
        XCTAssertEqual(calls, [])
        clock(start + 45)
        XCTAssertEqual(calls, ["done"], "the list closes when no auction is left")
        clock(start + 45.1)
        XCTAssertEqual(calls, ["done"], "and asks only once")
    }

    func testCountdownAddsTheServerOffsetAndFlipsOnTheSecond() throws {
        var calls: [String] = []
        let (runtime, push, clock) = try make { calls.append($0) }
        push(state([item("1", round: 2, remaining: 45)], timeDifference: 0.5))
        XCTAssertTrue(texts(runtime).contains { $0.hasSuffix("Raise Bid 0:45") })
        clock(start + 0.4)
        XCTAssertTrue(texts(runtime).contains { $0.hasSuffix("Raise Bid 0:45") })
        clock(start + 0.5)
        XCTAssertTrue(texts(runtime).contains { $0.hasSuffix("Raise Bid 0:44") })
        XCTAssertEqual(calls, [])
    }

    func testRaiseBidOpensTheAuctionAndCloses() throws {
        var calls: [String] = []
        let (runtime, push, _) = try make { calls.append($0) }
        push(state([item("1", round: 2, remaining: 45), item("2", round: 7, remaining: 9)]))
        handle(runtime, "bid", [.string("2")])
        XCTAssertEqual(calls, ["open:2", "done"])
    }
}
