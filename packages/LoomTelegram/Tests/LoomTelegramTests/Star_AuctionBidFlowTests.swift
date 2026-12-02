import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarAuctionBidFlowTests: XCTestCase {
    private final class Stub {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var payment: LoomCall?
        var data: [String: Value] = [
            "ready": true, "finished": false, "round": 1, "dropSize": 3,
            "balance": 4_000, "minimum": 500, "myMinimum": 600, "myBid": 500,
            "maximum": 10_000, "acquired": 2, "lastGift": 20, "giftTitle": "Auction Gift",
            "start": 100, "giftStart": 0, "nextDrop": 1_125, "timeDifference": 0.5,
            "giftsLeft": 12, "bidDate": 1, "top": [],
        ]
        var clock: ((Value) -> Void)?
        var clockArguments: [Value] = []
        var clockStops = 0

        func libraries() -> LoomLibraries {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("auctionBid.state") { args, _, update in
                self.calls.append("state \(args[0].text)")
                self.update = update
                update(.record(self.data))
                return {}
            }
            libraries.implementSource("time.now") { args, _, update in
                self.clockArguments = args
                self.clock = update
                update(.double(1_000))
                return { self.clockStops += 1 }
            }
            libraries.implement("auctionBid.estimate") { args in
                self.calls.append("estimate \(args[0].text)")
                return ["id": "me", "name": "My Bid", "avatar": "peer:1", "amount": args[0], "place": 1, "outbid": false, "rankWidth": 24]
            }
            libraries.implement("auctionBid.countdown") { args in .string("timer \(args[0].text)") }
            libraries.implement("auctionBid.starsLabel") { args in .string("\(args[0].text) Stars") }
            libraries.implementAction("auctionBid.submit") { args, call in
                self.calls.append("submit \(args.map(\.text).joined(separator: " "))")
                self.payment = call
            }
            for name in ["auctionBid.balanceHaptic", "auctionBid.openCustom", "auctionBid.topUp", "auctionBid.openAcquired", "auctionBid.placedNotice", "ui.done", "ui.menu", "ui.toast", "ui.shake", "ui.focus"] {
                libraries.implementAction(name) { args, _ in
                    self.calls.append(([name] + args.map(\.text)).joined(separator: " "))
                }
            }
            libraries.implement("format.number") { args in .string(args[0].text) }
            libraries.implement("text.digits") { args in .string(args[0].text.filter { $0.isASCII && $0.isNumber }) }
            libraries.implement("text.number") { args in
                Int(args[0].text.filter { $0.isASCII && $0.isNumber }).map(Value.int) ?? .null
            }
            return libraries
        }

        func publish() { update?(.record(data)) }
    }

    private func screen(_ stub: Stub, custom: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.auctionbid.loom"), encoding: .utf8)
        let libraries = stub.libraries()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], "gifts.auction.bid")
        XCTAssertEqual(document.meta["returnKey"], "primary")
        let state: [String: Value] = custom ? ["custom": true, "customText": "600", "customMaximum": 4_500, "customDropSize": 3] : [:]
        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        _ = runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var found: [String] = []
        func visit(_ element: Element) {
            if element.kind == .text { found.append(element.style.text) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return found
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func slide(_ value: Value, in runtime: LoomRuntime) throws {
        let slider = try XCTUnwrap(element("slider", in: runtime))
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [value])
        _ = runtime.flush()
    }

    private func reply(_ stub: Stub, _ values: [Value], in runtime: LoomRuntime) throws {
        let payment = try XCTUnwrap(stub.payment)
        let delivered = expectation(description: "Payment result delivered")
        payment.send("paymentResult", values)
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    func testSliderSnapPreviewPlacementAndRoundReset() throws {
        let stub = Stub()
        let runtime = try screen(stub)
        XCTAssertEqual(runtime.value(of: "amount"), 500)
        try slide(["progress": 0.9, "snap": true], in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), 4_000)
        XCTAssertNotNil(element("myBid", in: runtime))
        XCTAssertNotNil(element("bidder.me", in: runtime))
        XCTAssertEqual(stub.calls, ["state false", "auctionBid.balanceHaptic", "estimate 4000"])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stub.calls.filter { $0.hasPrefix("submit") }, ["submit 4000 false paymentResult"])
        XCTAssertEqual(runtime.value(of: "submitting"), true)
        try reply(stub, [.null, .null], in: runtime)
        XCTAssertEqual(runtime.value(of: "submitting"), false)
        XCTAssertEqual(runtime.value(of: "estimate"), .null)
        XCTAssertTrue(stub.calls.last?.hasPrefix("auctionBid.placedNotice ") == true)

        stub.data["round"] = 2
        stub.data["myBid"] = 0
        stub.data["minimum"] = 900
        stub.publish()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amount"), 900)
        XCTAssertEqual(runtime.value(of: "slider"), 0)
    }

    func testAcquiredCustomAndFinishedAuction() throws {
        let stub = Stub()
        let runtime = try screen(stub)
        try tap("acquired", in: runtime)
        try tap("addCustom", in: runtime)
        XCTAssertTrue(stub.calls.contains("auctionBid.openAcquired"))
        XCTAssertEqual(stub.calls.last, "auctionBid.openCustom 600 4500 3 customPlaced")
        stub.data["finished"] = true
        stub.publish()
        _ = runtime.flush()
        XCTAssertEqual(stub.calls.last, "ui.done")
    }

    func testCustomBidValidationMaxCancellationAndSuccess() throws {
        let stub = Stub()
        let runtime = try screen(stub, custom: true)
        XCTAssertEqual(stub.calls, ["state true", "ui.focus customAmount"])
        XCTAssertTrue(runtime.handle("input", ["customAmount", "5a00"]))
        XCTAssertEqual(runtime.value(of: "customText"), "500")
        XCTAssertTrue(runtime.handle("submit", ["customAmount"]))
        XCTAssertNotEqual(runtime.value(of: "error"), "")
        XCTAssertEqual(stub.calls.last, "ui.shake customAmount")

        try tap("max", in: runtime)
        XCTAssertEqual(runtime.value(of: "customText"), "4500")
        XCTAssertEqual(runtime.value(of: "error"), "")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stub.calls.last, "submit 4500 true paymentResult")
        try reply(stub, [.null, "Bid unavailable", .bool(false)], in: runtime)
        XCTAssertEqual(runtime.value(of: "error"), "Bid unavailable")

        XCTAssertTrue(runtime.handle("primary"))
        try reply(stub, [.null, .null, .bool(true)], in: runtime)
        XCTAssertEqual(runtime.value(of: "submitting"), false)
        XCTAssertTrue(runtime.handle("primary"))
        try reply(stub, [.null, .null], in: runtime)
        XCTAssertEqual(stub.calls.last, "ui.done true")
    }

    func testInsufficientFundsOpensTopUpWithoutSubmitting() throws {
        let stub = Stub()
        let runtime = try screen(stub)
        try slide(["progress": 1.0, "snap": false], in: runtime)
        XCTAssertEqual(runtime.value(of: "amount"), 10_000)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stub.calls.last, "auctionBid.topUp 10000")
        XCTAssertNil(stub.payment)
    }

    func testCountdownFollowsTheEngineClockAndServerOffset() throws {
        let stub = Stub()
        let runtime = try screen(stub)
        XCTAssertEqual(stub.clockArguments.first, 1000)
        XCTAssertEqual(stub.clockArguments.last?.isTruthy, true)
        XCTAssertTrue(texts(in: runtime).contains("timer 125"))
        XCTAssertTrue(texts(in: runtime).contains("Star.Auction.ActiveList.UntilNextDrop"))
        XCTAssertFalse(texts(in: runtime).contains("Star.Auction.Bid.PlaceEarlyBid"))
        stub.clock?(.double(1_010))
        XCTAssertTrue(texts(in: runtime).contains("timer 115"))
        stub.clock?(.double(1_124.6))
        XCTAssertTrue(texts(in: runtime).contains("timer 0"))
        XCTAssertEqual(stub.calls, ["state false"])
    }

    func testEarlyBidAndBeforeStartFollowTheClock() throws {
        let stub = Stub()
        stub.data["start"] = 1_100
        stub.data["giftStart"] = 1_050
        let runtime = try screen(stub)
        XCTAssertTrue(texts(in: runtime).contains("Star.Auction.Bid.PlaceEarlyBid"))
        XCTAssertTrue(texts(in: runtime).contains("Star.Auction.ActiveList.BeforeStart"))
        XCTAssertTrue(texts(in: runtime).contains("timer 50"))
        stub.clock?(.double(1_060))
        XCTAssertTrue(texts(in: runtime).contains("Star.Auction.Bid.PlaceEarlyBid"))
        XCTAssertFalse(texts(in: runtime).contains("Star.Auction.ActiveList.BeforeStart"))
        XCTAssertTrue(texts(in: runtime).contains("timer 65"))
        stub.clock?(.double(1_100))
        XCTAssertFalse(texts(in: runtime).contains("Star.Auction.Bid.PlaceEarlyBid"))
        XCTAssertTrue(texts(in: runtime).contains("Star.Auction.PlaceBid"))
    }

    func testCustomEditorDoesNotRunTheClockAndStopsItWithTheScreen() throws {
        let custom = Stub()
        _ = try screen(custom, custom: true)
        XCTAssertEqual(custom.clockArguments.last?.isTruthy, false)

        let stub = Stub()
        let runtime = try screen(stub)
        runtime.stopSources()
        XCTAssertEqual(stub.clockStops, 1)
    }
}
