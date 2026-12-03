import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class StarGiftOfferFlowTests: XCTestCase {
    private final class Calls {
        var shakes: [[Value]] = []
        var menus: [[Value]] = []
        var confirmations: [[Value]] = []
        var funds: [[Value]] = []
        var results: [[Value]] = []
        var menuReply: LoomCall?
        var confirmationReply: LoomCall?
        var updateBalances: ((Value) -> Void)?
    }

    private func balances(stars: Int = 1000, ton: Int = 1_000_000_000, fee: Value = .null) -> Value {
        ["stars": .int(stars), "ton": .int(ton), "messageFee": fee]
    }

    private func screen(_ calls: Calls, currency: Value = "XTR", debug: Bool = false, balance: Value? = nil, restrictsTrading: Bool = false, environment: LoomEnvironment? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift_offer.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("giftOffer.details") { _, _, update in
            update(["giftTitle": "Desk Calendar", "giftNumber": 234, "peerTitle": "Amira Hassan", "compactPeerTitle": "Amira",
                    "minStars": 125, "maxStars": 1000, "minTon": 1, "maxTon": 2_000_000_000,
                    "starRate": 0.012, "tonRate": 3, "debug": .bool(debug)])
            return {}
        }
        libraries.implementSource("giftOffer.balances") { _, _, update in
            calls.updateBalances = update
            update(balance ?? self.balances())
            return { calls.updateBalances = nil }
        }
        libraries.implement("giftOffer.tonAmount") { args in
            let raw = args[0].text
            if raw.isEmpty { return .int(0) }
            let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2, (parts.last?.count ?? 0) <= 9, let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), value >= 0 else { return .null }
            let amount = NSDecimalNumber(decimal: value * 1_000_000_000)
            return .int(amount.intValue)
        }
        libraries.implement("giftOffer.amountLabel") { args in
            if args[0] == "TON" {
                return .string("\(Decimal(args[1].asInt ?? 0) / 1_000_000_000) TON")
            }
            return .string("\(args[1].text) Stars")
        }
        libraries.implement("giftOffer.fiat") { args in
            let value = args[0].asDouble ?? 0
            guard value > 0 else { return "" }
            return .string("~$\(value * (args[1].asDouble ?? 0))")
        }
        libraries.implement("giftOffer.confirmedResult") { args in
            ["offer": args[0], "token": "offer-token"]
        }
        libraries.implementAction("giftOffer.fund") { args, _ in calls.funds.append(args) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args) }
        libraries.implementAction("ui.menu") { args, call in calls.menus.append(args); calls.menuReply = call }
        libraries.implement("giftOffer.amountValue") { args in
            args[0] == "TON" ? .string("\(Decimal(args[1].asInt ?? 0) / 1_000_000_000)") : .string(args[1].text)
        }
        libraries.implementAction("giftOffer.confirm") { args, call in calls.confirmations.append(args); calls.confirmationReply = call }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], "modal")
        XCTAssertEqual(doc.meta["analytics"], "gifts.offer")
        XCTAssertEqual(doc.meta["returnKey"], "primary")
        let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["currency": currency, "restrictsTrading": .bool(restrictsTrading)], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root), id)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try element(runtime, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private func input(_ runtime: LoomRuntime, _ value: String) throws {
        let field = try element(runtime, "amount")
        runtime.set("amountText", .string(value))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field)
    }

    private func reply(_ call: LoomCall, _ event: String, _ arguments: [Value] = []) {
        call.send(event, arguments)
        let handled = expectation(description: "Handled \(event)")
        DispatchQueue.main.async { handled.fulfill() }
        wait(for: [handled], timeout: 1)
    }

    func testUserOverridesCannotAuthorizeAnOfferResult() {
        let source = """
        import giftOffer
        import ui
        Button("Offer") { ui.done(giftOffer.confirmedResult(nil)) }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(source, libraries: LoomTelegramLibraries.registry(), trust: .user)) { error in
            XCTAssertTrue(String(describing: error).contains("giftOffer.confirmedResult"))
        }
    }

    func testInvalidDraftsShakeAndValidDraftEnablesOffer() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(runtime.value(of: "button"), ["title": "StarGift.Offer.EnterOffer", "enabled": false])
        XCTAssertTrue(runtime.handle("primary"))
        try input(runtime, "124")
        try tap(runtime, "amount")
        try input(runtime, "-125")
        XCTAssertEqual(runtime.value(of: "amountText"), "124")
        try input(runtime, "999999999999999999999")
        XCTAssertEqual(runtime.value(of: "amountText"), "124")
        try input(runtime, "1001")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, [["amount"], ["amount"], ["amount"]])
        XCTAssertTrue(calls.confirmations.isEmpty)
        try input(runtime, "125")
        let quote = try element(runtime, "estimate")
        XCTAssertEqual(quote.style.text, "~$1.5")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 1)
    }

    func testCurrencyPillsConvertAndRepeatSelectionKeepsDraft() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input(runtime, "250")
        try tap(runtime, "ton")
        XCTAssertEqual(runtime.value(of: "currency"), "TON")
        XCTAssertEqual(runtime.value(of: "amountText"), "1.0")
        try input(runtime, "1.25")
        try tap(runtime, "ton")
        XCTAssertEqual(runtime.value(of: "amountText"), "1.25")
        try tap(runtime, "stars")
        XCTAssertEqual(runtime.value(of: "currency"), "XTR")
        XCTAssertEqual(runtime.value(of: "amountText"), "312")
    }

    func testRestrictedStorefrontKeepsStarsOfferWithoutCurrencySwitch() throws {
        let calls = Calls()
        let runtime = try screen(calls, restrictsTrading: true)
        var hasTonPill = false
        runtime.root.forEachDescendant { hasTonPill = hasTonPill || $0.style.id == "ton" }
        XCTAssertFalse(hasTonPill)
        XCTAssertTrue(runtime.handle("currencyPicked", ["TON"]))
        XCTAssertEqual(runtime.value(of: "currency"), "XTR")
        try input(runtime, "250")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 1)
    }

    func testDurationMenuAndConfirmedResultPreserveWholeFee() throws {
        let calls = Calls()
        let fee: Value = ["value": 15, "nanos": 125]
        let environment = DefaultEnvironment(strings: ["Timer.Days_other": "%d days", "Timer.Hours_other": "%d hours"])
        let runtime = try screen(calls, debug: true, balance: balances(fee: fee), environment: environment)
        let row = try element(runtime, "duration")
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        try tap(runtime, "duration")
        XCTAssertEqual(calls.menus.count, 2)
        let items = LoomMenuItem.parse(try XCTUnwrap(calls.menus.last?[1]))
        XCTAssertEqual(items.map(\.reply), [120, 21600, 43200, 86400, 129600, 172800, 259200])
        XCTAssertNotEqual(items[3].title, items[4].title)
        XCTAssertEqual(items.map(\.checked), [false, false, false, false, false, true, false])
        let menu = try XCTUnwrap(calls.menuReply)
        reply(menu, "durationPicked", [777])
        XCTAssertEqual(runtime.value(of: "duration"), 172800)
        reply(menu, "durationPicked", [129600])
        XCTAssertEqual(runtime.value(of: "duration"), 129600)

        try input(runtime, "250")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 2)
        let confirmation = try XCTUnwrap(calls.confirmations.last)
        XCTAssertEqual(confirmation[0], "offerConfirmed")
        XCTAssertEqual(confirmation[1], "StarGift.Offer.ConfirmTitle")
        XCTAssertEqual(confirmation[3], "StarGift.Offer.PayButton")
        let rows = try XCTUnwrap(confirmation[5].asList)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(Array(rows.prefix(2)), [
            ["label": "StarGift.Offer.OfferLabel", "value": "250", "currency": "XTR"],
            ["label": "StarGift.Offer.MessageFee", "value": "15", "currency": "XTR"],
        ])
        guard case let .record(duration) = rows[2] else { return XCTFail("duration row") }
        XCTAssertEqual(duration["label"], "StarGift.Offer.ConfirmationDuration")
        XCTAssertEqual(duration["value"], "1 days")
        XCTAssertNil(duration["currency"])
        let confirmationReply = try XCTUnwrap(calls.confirmationReply)
        reply(confirmationReply, "offerConfirmed")
        reply(confirmationReply, "offerConfirmed")
        XCTAssertEqual(calls.results, [[["offer": ["currency": "XTR", "amount": 250, "duration": 129600, "fee": fee], "token": "offer-token"]]])
        XCTAssertEqual(runtime.value(of: "pending"), .null)
    }

    func testStarsTopUpUsesPriceOrCombinedPriceAndFee() throws {
        let calls = Calls()
        let fee: Value = ["value": 50, "nanos": 0]
        let runtime = try screen(calls, balance: balances(stars: 200, fee: fee))
        try input(runtime, "250")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.funds, [["XTR", 250]])
        XCTAssertTrue(calls.confirmations.isEmpty)

        calls.updateBalances?(balances(stars: 275, fee: fee))
        XCTAssertTrue(runtime.handle("primary"))
        reply(try XCTUnwrap(calls.confirmationReply), "offerConfirmed")
        XCTAssertEqual(calls.funds, [["XTR", 250], ["XTR", 300]])
        XCTAssertTrue(calls.results.isEmpty)

        calls.updateBalances?(balances(stars: 300, fee: fee))
        XCTAssertTrue(runtime.handle("primary"))
        reply(try XCTUnwrap(calls.confirmationReply), "offerConfirmed")
        XCTAssertEqual(calls.results, [[["offer": ["currency": "XTR", "amount": 250, "duration": 172800, "fee": fee], "token": "offer-token"]]])
    }

    func testTonUsesNanotonsAndChecksTheFeeAgainstStars() throws {
        let calls = Calls()
        let fee: Value = ["value": 50, "nanos": 0]
        let runtime = try screen(calls, currency: "TON", balance: balances(stars: 1, ton: 900_000_000, fee: fee))
        try tap(runtime, "duration")
        XCTAssertEqual(LoomMenuItem.parse(try XCTUnwrap(calls.menus.last?[1])).count, 6)
        try input(runtime, "1.000000001")
        try input(runtime, "1.0000000001")
        XCTAssertEqual(runtime.value(of: "amountText"), "1.000000001")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.funds, [["TON", 100_000_001]])

        calls.updateBalances?(balances(stars: 1, ton: 1_000_000_001, fee: fee))
        XCTAssertTrue(runtime.handle("primary"))
        reply(try XCTUnwrap(calls.confirmationReply), "offerConfirmed")
        XCTAssertEqual(calls.funds, [["TON", 100_000_001], ["XTR", 50]])

        calls.updateBalances?(balances(stars: 50, ton: 1_000_000_001, fee: fee))
        XCTAssertTrue(runtime.handle("primary"))
        reply(try XCTUnwrap(calls.confirmationReply), "offerConfirmed")
        XCTAssertEqual(calls.results, [[["offer": ["currency": "TON", "amount": 1_000_000_001, "duration": 172800, "fee": fee], "token": "offer-token"]]])
    }
}
