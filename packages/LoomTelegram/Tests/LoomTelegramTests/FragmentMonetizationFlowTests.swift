// Legacy behaviour (FragmentMonetizationController), each asserted below:
// 1. The header text is the channel or bot promo; its link opens the rewards introduction for that peer type (testTonOnly…).
// 2. While loading: skeleton impressions and ad revenue charts, two overview and three transaction skeleton rows (testLoadingSkeletonAndCharts).
// 3. Once loaded: the impressions (hourly), ad revenue (TON) and Stars revenue (XTR) charts each in their own section, only when the graph isn't empty; loading, failed and loaded graphs are the StatsChart record's state (testLoadingSkeletonAndCharts).
// 4. Overview of available and total rewards, TON with the Stars amount beside it when Stars stats exist (testLoadingSkeletonAndCharts).
// 5. TON balance section only for a positive TON balance; withdraw is enabled only for the creator with withdrawals configured; the footer text follows the configuration (testTonOnly…, testTonWithdrawalDisabled).
// 6. TON withdraw: eligibility check; password asks for the two-step password for the full balance (amount nil) and opens the returned URL; tooFresh shows the eligibility alert; any other refusal shows UnknownError; no refusal does nothing (testTonOnly…, testTonWithdrawalResults).
// 7. Stars balance section when Stars stats exist; withdraw is locked with a countdown until the next withdrawal time; Buy Ads opens the ads URL (testStarsUnlock…, testChannelSwitches…).
// 8. Stars withdraw: the amount form, then the eligibility check behind the modal progress, then the password prompt with that amount; tooFresh shows the eligibility alert, other refusals nothing (testStarsUnlock…).
// 9. Amount form: digits only, clamped to the balance with a shake; withdraw only between the minimum and the balance; the close button returns no amount (testAmountForm…, testDismissAmountForm…).
// 10. The affiliate program row when starref_connect_allowed, opening the peer's affiliate program (testChannelSwitches…).
// 11. Transactions: TON and Stars tabs when both have rows, falling back to the one with rows; a row opens its transaction; Show More loads the selected currency's next page (testChannelSwitches…).
// 12. Paid media transactions show their thumbnail capture-protected with 10 pt corners (testPaidMediaRowIsCaptureProtected).
// 13. Channels get Switch Off Ads with the boost level badge: at the required level it toggles the restriction, below it shows the boosts modal, before the boost status is known nothing (testChannelSwitches…, testAdsWaitForBoostStatus).
// Changed on purpose: the TON-only screen lists TON transactions (legacy showed none without a Stars history); Return with an amount below the minimum does nothing (legacy sent it and the server refused it); eligibility is checked on tap instead of once when the screen opens.
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class FragmentMonetizationFlowTests: XCTestCase {
    private final class Fixture {
        var calls: [String] = []
        var arguments: [[Value]] = []
        var updateAds: ((Value) -> Void)?
        var updateRevenue: ((Value) -> Void)?
        var updateTime: ((Value) -> Void)?
        var currentTime: Value = .int(1000)
        var handlers: [String: LoomCall] = [:]

        var initialRevenue: Value?
        var initialAds: Value = .record(["level": .int(5), "restricted": .bool(false), "ready": .bool(true), "unlocked": .bool(false)])

        func runtime(state: [String: Value] = [:], tonOnly: Bool = false) throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("MonetizationUI/Sources/MonetizationUI/Loom/monetization.revenue.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("monetization.revenue") { [weak self] args, _, update in
                if args.first != .bool(true) {
                    self?.updateRevenue = update
                    update(self?.initialRevenue ?? Self.revenue(tonOnly: tonOnly))
                }
                return {}
            }
            libraries.implementSource("monetization.adControls") { [weak self] args, _, update in
                if args.first == .bool(true) {
                    self?.updateAds = update
                    update(self?.initialAds ?? .null)
                }
                return {}
            }
            libraries.implementSource("time.now") { [weak self] _, _, update in
                self?.updateTime = { [weak self] time in
                    self?.currentTime = time
                    update(time)
                }
                update(self?.currentTime ?? .int(1000))
                return {}
            }
            for action in [
                "openPromo", "openAffiliate", "loadTransactions", "openTransaction", "setAdsRestricted", "showAdBoosts",
                "chooseWithdrawalAmount", "checkWithdrawal", "authorizeWithdrawal"
            ].map({ "monetization." + $0 }) + ["ui.done", "ui.info", "ui.shake", "navigate.link"] {
                libraries.implementAction(action) { [weak self] args, call in
                    self?.calls.append(action)
                    self?.arguments.append(args)
                    self?.handlers[action] = call
                }
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let runtime = LoomRuntime(document: document, initialState: state, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }

        static func revenue(tonOnly: Bool = false, unlockAt: Int = 0) -> Value {
            let balance = Value.record(["amount": .int(5000), "text": .string("5000"), "usd": .string("$50"), "positive": .bool(true)])
            func row(_ id: String) -> Value {
                .record(["id": .string(id), "title": .string("Fragment"), "date": .string("November 21"),
                         "amount": .string("+5000"), "size": .int(40), "radius": .int(20),
                         "image": .string("icon.fragmentTransactionFragment"), "negative": .bool(false)])
            }
            return .record([
                "loaded": .bool(true), "isBot": .bool(tonOnly), "isChannel": .bool(!tonOnly),
                "clockOffset": .int(0), "unlockAt": .int(unlockAt), "hasStarsHistory": .bool(!tonOnly),
                "ton": balance, "totalTon": balance, "stars": tonOnly ? .null : balance, "totalStars": tonOnly ? .null : balance,
                "tonWithdrawal": .bool(true), "canWithdrawTon": .bool(true), "canWithdrawStars": .bool(true),
                "adsURL": .string("https://fragment.com/ads"), "affiliate": .bool(true),
                "tonRows": .list([row("ton-row")]), "starRows": .list(tonOnly ? [] : [row("stars-row")]),
                "moreTon": .bool(true), "moreStars": .bool(!tonOnly)
            ])
        }

        func reply(_ action: String, _ name: String, _ values: [Value]) throws {
            let handled = XCTestExpectation(description: name)
            try XCTUnwrap(handlers["monetization." + action], "Missing \(action)").send(name, values)
            DispatchQueue.main.async { handled.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [handled], timeout: 1), .completed)
        }
    }

    private func element(_ id: String, _ runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return match
    }

    private func image(_ name: String, _ runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.image == name { match = $0 } }
        return match
    }

    private func text(_ value: String, _ runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.text == value { match = $0 } }
        return match
    }

    private func mediaSource(in id: String, _ runtime: LoomRuntime) -> String? {
        guard let container = element(id, runtime) else { return nil }
        var source: String?
        container.forEachDescendant { if source == nil, ($0.kind == .chart || $0.kind == .vstack), $0.style.id.hasPrefix("chart:") { source = $0.style.id } }
        return source
    }

    private func tap(_ id: String, _ runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, runtime), "Missing \(id)")
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    func testChannelSwitchesHistoryAndRoutesRowActions() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        try tap("ton-row", runtime)
        try tap("load-more", runtime)
        try tap("tab.transactions.1", runtime)
        XCTAssertEqual(runtime.value(of: "currency"), .string("XTR"))
        XCTAssertNil(element("ton-row", runtime))
        try tap("stars-row", runtime)
        try tap("load-more", runtime)
        try tap("buy-ads", runtime)
        try tap("ads", runtime)
        try XCTUnwrap(fixture.updateAds)(.record(["level": .int(5), "restricted": .bool(true), "ready": .bool(true), "unlocked": .bool(true)]))
        _ = runtime.flush()
        try tap("ads", runtime)
        try tap("affiliate", runtime)

        XCTAssertEqual(fixture.calls, [
            "monetization.openTransaction", "monetization.loadTransactions", "monetization.openTransaction",
            "monetization.loadTransactions", "navigate.link", "monetization.showAdBoosts",
            "monetization.setAdsRestricted", "monetization.openAffiliate"
        ])
        XCTAssertEqual(fixture.arguments, [
            [.string("ton-row")], [.string("TON")], [.string("stars-row")], [.string("XTR")],
            [.string("https://fragment.com/ads")], [], [.bool(false)], []
        ])
    }

    func testTonOnlyShowsTheBotPromoAndRequestsTheFullBalance() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tonOnly: true)
        XCTAssertNil(element("withdraw-stars", runtime))
        XCTAssertNil(element("tab.transactions.1", runtime))
        XCTAssertNil(element("ads", runtime))
        let promo = try XCTUnwrap(element("promo", runtime))
        runtime.perform(action: try XCTUnwrap(promo.style.onLink), on: promo, arguments: [.string("")])
        try tap("withdraw-ton", runtime)
        try tap("withdraw-ton", runtime)
        XCTAssertEqual(runtime.value(of: "checking"), .bool(true))
        try fixture.reply("checkWithdrawal", "withdrawalChecked", [.string("password")])
        try fixture.reply("authorizeWithdrawal", "withdrawalURL", [.string("https://fragment.com/withdraw")])
        _ = runtime.flush()

        XCTAssertEqual(fixture.calls, ["monetization.openPromo", "monetization.checkWithdrawal", "monetization.authorizeWithdrawal", "navigate.link"])
        XCTAssertEqual(fixture.arguments, [[.bool(true)], [.string("withdrawalChecked"), .bool(false)], [.string("withdrawalURL"), .null], [.string("https://fragment.com/withdraw")]])
        XCTAssertEqual(runtime.value(of: "checking"), .bool(false))
    }

    func testStarsUnlockAndEligibilityError() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        try XCTUnwrap(fixture.updateRevenue)(Fixture.revenue(unlockAt: 1010))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "countdown"), .bool(true))
        try tap("withdraw-stars", runtime)
        XCTAssertTrue(fixture.calls.isEmpty)
        try XCTUnwrap(fixture.updateTime)(.int(1011))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "countdown"), .bool(false))

        try tap("withdraw-stars", runtime)
        try fixture.reply("chooseWithdrawalAmount", "withdrawalChosen", [.int(2500)])
        XCTAssertEqual(fixture.arguments.last, [.string("withdrawalChecked"), .bool(true)])
        try fixture.reply("checkWithdrawal", "withdrawalChecked", [.string("password")])
        XCTAssertEqual(fixture.arguments.last, [.string("withdrawalURL"), .int(2500)])

        try tap("withdraw-stars", runtime)
        try fixture.reply("chooseWithdrawalAmount", "withdrawalChosen", [.int(1500)])
        try fixture.reply("checkWithdrawal", "withdrawalChecked", [.string("tooFresh")])
        XCTAssertEqual(fixture.calls.last, "ui.info")
        XCTAssertEqual(fixture.arguments.last, [.string("Monetization.Withdraw.Error.Text")])
        XCTAssertEqual(runtime.value(of: "withdrawal"), .int(1500))
        XCTAssertEqual(runtime.value(of: "checking"), .bool(false))

        for result in ["unknown", "none"] {
            let before = fixture.calls.count
            try tap("withdraw-stars", runtime)
            try fixture.reply("chooseWithdrawalAmount", "withdrawalChosen", [.int(1200)])
            try fixture.reply("checkWithdrawal", "withdrawalChecked", [.string(result)])
            XCTAssertEqual(Array(fixture.calls[before...]), ["monetization.chooseWithdrawalAmount", "monetization.checkWithdrawal"], result)
            XCTAssertEqual(runtime.value(of: "checking"), .bool(false))
        }
    }

    func testTonWithdrawalResults() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(tonOnly: true)
        let expected: [(String, [String], [[Value]])] = [
            ("tooFresh", ["monetization.checkWithdrawal", "ui.info"], [[.string("withdrawalChecked"), .bool(false)], [.string("Monetization.Withdraw.Error.Text")]]),
            ("unknown", ["monetization.checkWithdrawal", "ui.info"], [[.string("withdrawalChecked"), .bool(false)], [.string("UnknownError")]]),
            ("none", ["monetization.checkWithdrawal"], [[.string("withdrawalChecked"), .bool(false)]])
        ]
        for (result, calls, arguments) in expected {
            fixture.calls = []
            fixture.arguments = []
            try tap("withdraw-ton", runtime)
            try fixture.reply("checkWithdrawal", "withdrawalChecked", [.string(result)])
            _ = runtime.flush()
            XCTAssertEqual(fixture.calls, calls, result)
            XCTAssertEqual(fixture.arguments, arguments, result)
            XCTAssertEqual(runtime.value(of: "checking"), .bool(false))
        }
    }

    func testTonWithdrawalDisabled() throws {
        let fixture = Fixture()
        guard case var .record(revenue) = Fixture.revenue(tonOnly: true) else { return XCTFail() }
        revenue["canWithdrawTon"] = .bool(false)
        revenue["tonWithdrawal"] = .bool(false)
        fixture.initialRevenue = .record(revenue)
        let runtime = try fixture.runtime(tonOnly: true)
        let button = try XCTUnwrap(element("withdraw-ton", runtime))
        XCTAssertTrue(button.style.disabled)
        try tap("withdraw-ton", runtime)
        XCTAssertTrue(fixture.calls.isEmpty)
        XCTAssertNotNil(text("Monetization.Balance.ComingLaterInfo", runtime))
        XCTAssertNil(text("Monetization.BalanceInfo", runtime))

        revenue["ton"] = .record(["amount": .int(0), "text": .string("0"), "usd": .string("$0"), "positive": .bool(false)])
        try XCTUnwrap(fixture.updateRevenue)(.record(revenue))
        _ = runtime.flush()
        XCTAssertNil(element("withdraw-ton", runtime))
    }

    func testLoadingSkeletonAndCharts() throws {
        let fixture = Fixture()
        fixture.initialRevenue = .null
        let runtime = try fixture.runtime()
        XCTAssertNotNil(element("promo", runtime))
        XCTAssertNil(element("topHoursSkeleton", runtime))
        XCTAssertNil(element("withdraw-ton", runtime))

        func chart(_ source: String, _ state: String) -> Value { .record(["source": .string(source), "state": .string(state)]) }
        let zero = Value.record(["amount": .int(0), "text": .string("0"), "usd": .string("$0"), "positive": .bool(false)])
        let loading: [String: Value] = [
            "loaded": .bool(false), "ton": zero, "totalTon": zero, "stars": .null, "totalStars": .null,
            "skeletonCharts": .list([chart("chart:topHoursSkeleton#1", "skeleton"), chart("chart:adRevenueSkeleton#2", "skeleton")]),
            "graphs": .list([]), "tonRows": .list([]), "starRows": .list([]), "clockOffset": .int(0), "unlockAt": .int(0)
        ]
        try XCTUnwrap(fixture.updateRevenue)(.record(loading))
        _ = runtime.flush()
        XCTAssertEqual(mediaSource(in: "topHoursSkeleton", runtime), "chart:topHoursSkeleton#1")
        XCTAssertEqual(mediaSource(in: "adRevenueSkeleton", runtime), "chart:adRevenueSkeleton#2")
        XCTAssertNotNil(text("Monetization.TransactionsTitle", runtime))
        XCTAssertNil(text("Monetization.Overview.Available", runtime))

        guard case var .record(loaded) = Fixture.revenue() else { return XCTFail() }
        loaded["graphs"] = .list([
            .record(["title": .string("Monetization.ImpressionsTitle"), "chart": chart("chart:topHours#3", "chart")]),
            .record(["title": .string("Monetization.AdRevenueTitle"), "chart": chart("chart:adRevenue#4", "error")]),
            .record(["title": .string("Fragment.Stars.RevenueTitle"), "chart": chart("chart:starsRevenue#5", "skeleton")])
        ])
        try XCTUnwrap(fixture.updateRevenue)(.record(loaded))
        _ = runtime.flush()
        XCTAssertNil(element("topHoursSkeleton", runtime))
        XCTAssertEqual(mediaSource(in: "Monetization.ImpressionsTitle", runtime), "chart:topHours#3")
        XCTAssertEqual(mediaSource(in: "Monetization.AdRevenueTitle", runtime), "chart:adRevenue#4")
        XCTAssertEqual(mediaSource(in: "Fragment.Stars.RevenueTitle", runtime), "chart:starsRevenue#5")
        XCTAssertNotNil(text("Monetization.Overview.Available", runtime))
        XCTAssertNotNil(text("Monetization.Overview.Total", runtime))
        XCTAssertNotNil(element("withdraw-ton", runtime))
        XCTAssertNotNil(element("withdraw-stars", runtime))

        loaded["graphs"] = .list([])
        try XCTUnwrap(fixture.updateRevenue)(.record(loaded))
        _ = runtime.flush()
        XCTAssertNil(element("Monetization.ImpressionsTitle", runtime))
    }

    func testPaidMediaRowIsCaptureProtected() throws {
        let fixture = Fixture()
        guard case var .record(revenue) = Fixture.revenue(tonOnly: true) else { return XCTFail() }
        revenue["tonRows"] = .list([
            .record(["id": .string("paid-row"), "title": .string("Paid media"), "date": .string("November 21"), "amount": .string("+5"),
                     "size": .int(44), "radius": .int(10), "protected": .bool(true), "image": .string("media:paid-row"), "negative": .bool(false)]),
            .record(["id": .string("peer-row"), "title": .string("Peer"), "date": .string("November 21"), "amount": .string("+5"),
                     "size": .int(44), "radius": .int(22), "protected": .bool(false), "image": .string("avatar:1"), "negative": .bool(false)])
        ])
        fixture.initialRevenue = .record(revenue)
        let runtime = try fixture.runtime(tonOnly: true)
        let paid = try XCTUnwrap(image("media:paid-row", runtime))
        XCTAssertTrue(paid.style.preventsCapture)
        XCTAssertTrue("\(paid.style.corners)".contains("10"), "\(paid.style.corners)")
        let peer = try XCTUnwrap(image("avatar:1", runtime))
        XCTAssertFalse(peer.style.preventsCapture)
        XCTAssertTrue("\(peer.style.corners)".contains("22"), "\(peer.style.corners)")
    }

    func testAdsWaitForBoostStatus() throws {
        let fixture = Fixture()
        fixture.initialAds = .record(["level": .int(5), "restricted": .bool(false), "ready": .bool(false), "unlocked": .bool(false)])
        let runtime = try fixture.runtime()
        try tap("ads", runtime)
        XCTAssertTrue(fixture.calls.isEmpty)
        XCTAssertNotNil(image("icon.fragmentBoostLevel.5", runtime))
        try XCTUnwrap(fixture.updateAds)(.record(["level": .int(5), "restricted": .bool(false), "ready": .bool(true), "unlocked": .bool(true)]))
        _ = runtime.flush()
        try tap("ads", runtime)
        XCTAssertEqual(fixture.calls, ["monetization.setAdsRestricted"])
        XCTAssertEqual(fixture.arguments, [[.bool(true)]])
    }

    func testAmountFormValidatesReturnAndReturnsOneWholeAmount() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(state: ["amountEntry": .bool(true), "withdrawalMinimum": .int(1000), "withdrawalMaximum": .int(5000)])
        XCTAssertNil(element("promo", runtime))
        XCTAssertTrue(runtime.handle("input", [.string("1,23")]))
        XCTAssertTrue(runtime.handle("submit", [.string("amount")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amount"), .string("123"))
        XCTAssertTrue(fixture.calls.isEmpty)
        XCTAssertNil(element("withdraw-confirm", runtime))

        XCTAssertTrue(runtime.handle("input", [.string("9999999999999999999999")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amount"), .string("5000"))
        try tap("withdraw-confirm", runtime)
        XCTAssertTrue(runtime.handle("submit", [.string("amount")]))
        XCTAssertEqual(fixture.calls, ["ui.shake", "ui.done"])
        XCTAssertEqual(fixture.arguments, [[.string("amount")], [.int(5000)]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }

    func testDismissAmountFormWithoutReturningAnAmount() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(state: ["amountEntry": .bool(true)])
        try tap("dismiss", runtime)
        XCTAssertEqual(fixture.calls, ["ui.done"])
        XCTAssertEqual(fixture.arguments, [[]])
    }
}
