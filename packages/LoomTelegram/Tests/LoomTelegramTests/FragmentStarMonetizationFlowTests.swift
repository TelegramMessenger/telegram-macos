import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-232):
// - Opening reloads StarsRevenueStatsContext and loads the first all / incoming / outgoing transaction pages
// - Until revenue stats arrive: skeleton (chart, overview, balance, transactions)
// - Revenue chart shown when the graph is not empty, with detail loading via revenueContext.loadDetailedGraph
// - Overview: available balance and current total with USD; balance card with available balance
// - Withdraw button enabled only when withdrawals are enabled, the balance is positive and nextWithdrawalTimestamp has passed (countdown until then)
// - Withdraw opens the amount modal; submit -> checkStarsRevenueWithdrawalAvailability: requestPassword -> InputPasswordController -> requestStarsRevenueWithdrawalUrl -> open the URL; too-fresh / 2FA missing -> "Monetization.Withdraw.Error.Text" alert
// - Buy ads button only for peers other than the account itself; opens requestStarsRevenueAdsAccountlUrl's URL once it is known
// - Transactions section only when there are transactions; filter tabs: all, plus incoming / outgoing when non-empty
// - Transaction tap opens Star_TransactionScreen with a morph from the row
// - "Show more" loads the next page of the selected filter, a spinner while loading, nothing when the page is complete

final class FragmentStarMonetizationFlowTests: XCTestCase {
    private final class Harness {
        let runtime: LoomRuntime
        var calls: [[String]] { capabilities.calls }
        private let capabilities: Capabilities

        private final class Capabilities {
            var calls: [[String]] = []
            var updateDashboard: ((Value) -> Void)?
            var updateClock: ((Value) -> Void)?
            var now = 100
        }

        init(_ initial: Value) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("MonetizationUI/Sources/MonetizationUI/Loom/monetization.stars.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let capabilities = Capabilities()
            self.capabilities = capabilities
            libraries.implementSource("starMonetization.dashboard") { _, _, update in
                capabilities.updateDashboard = update
                update(initial)
                return {}
            }
            libraries.implementSource("time.now") { _, _, update in
                capabilities.updateClock = update
                update(.int(capabilities.now))
                return {}
            }
            libraries.implement("format.currency") { args in .string(args[0].text) }
            libraries.implement("format.duration") { args in
                let seconds = args[0].asInt ?? 0
                return .string("\(seconds / 60):\(String(format: "%02d", seconds % 60))")
            }
            libraries.implement("format.dateTime") { args in .string("date \(args[0].text)") }
            for action in ["starMonetization.loadMore", "starMonetization.transaction", "starMonetization.withdraw", "starMonetization.withdrawPassword", "ui.info", "navigate.link"] {
                libraries.implementAction(action) { args, _ in capabilities.calls.append([action] + args.map(\.text)) }
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["analytics"], .string("peer_info.stars_balance"))
            runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func publish(_ value: Value) {
            capabilities.updateDashboard?(value)
            _ = runtime.flush()
        }

        func tick(_ now: Int) {
            capabilities.now = now
            capabilities.updateClock?(.int(now))
            _ = runtime.flush()
        }

        func row(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }
    }

    private func transaction(_ id: String, amount: String, source: String) -> Value {
        .record([
            "id": .string(id), "source": .string(source), "title": .string(""), "date": .string("21.11.2026"), "description": .null,
            "amount": .string(amount), "positive": .bool(!amount.hasPrefix("-")), "negative": .bool(amount.hasPrefix("-")), "image": .string(""),
            "isTon": .bool(false), "mediaPurchase": .bool(false), "gift": .bool(false), "giftPreview": .bool(false), "giftResale": .bool(false), "giftBid": .bool(false),
            "refund": .bool(false), "sentGift": .bool(false), "reaction": .bool(false), "prize": .bool(false), "paidMessages": .null,
            "premiumMonths": .null, "commission": .null, "broadcast": .null, "subscription": .null, "tonTitle": .string(""), "failed": .bool(false), "pending": .bool(false),
        ])
    }

    private func dashboard(incoming: Bool = true, outgoing: Bool = true, loading: Bool = false, deadline: Value = .null, canWithdraw: Bool = true, ads: Value = .null, chart: Value = .null) -> Value {
        let received = incoming ? [transaction("transaction.received", amount: "100", source: "appStore")] : []
        let sent = outgoing ? [transaction("transaction.sent", amount: "-50", source: "fragment")] : []
        func page(_ rows: [Value], more: Bool = false, loading: Bool = false) -> Value {
            .record(["rows": .list(rows), "canLoadMore": .bool(more), "loading": .bool(loading)])
        }
        return .record([
            "loaded": .bool(true), "available": .int(5000), "availablePositive": .bool(true), "availableUSD": .string("$65.18"),
            "current": .int(7500), "currentUSD": .string("$97.5"), "withdrawEnabled": .bool(canWithdraw), "withdrawalDeadline": deadline,
            "clockOffset": .int(10), "showAds": .bool(true), "adsUrl": ads, "chart": chart,
            "pages": .record(["all": page(received + sent, more: true), "incoming": page(received), "outgoing": page(sent, more: true, loading: loading)]),
        ])
    }

    func testLoadsAndFiltersTransactionsThenPagesTheSelectedDirection() throws {
        let harness = try Harness(.record(["loaded": .bool(false), "chart": chart("skeleton")]))
        XCTAssertNotNil(harness.row("revenueChart"))
        XCTAssertNil(harness.row("withdraw"))
        harness.publish(dashboard())
        XCTAssertNotNil(harness.row("transaction.received"))
        XCTAssertNotNil(harness.row("transaction.sent"))
        try harness.tap("tab.transactions.2")
        XCTAssertEqual(harness.runtime.value(of: "mode"), .string("outgoing"))
        XCTAssertNil(harness.row("transaction.received"))
        try harness.tap("transaction.sent")
        try harness.tap("showMore")
        harness.publish(dashboard(loading: true))
        XCTAssertNotNil(harness.row("loadingMore"))
        XCTAssertNil(harness.row("showMore"))
        harness.publish(dashboard(outgoing: false))
        XCTAssertEqual(harness.runtime.value(of: "mode"), .string("all"))
        XCTAssertEqual(harness.calls, [["starMonetization.transaction", "transaction.sent"], ["starMonetization.loadMore", "outgoing"]])
    }

    func testOutgoingTabUsesItsModeWhenIncomingHasNoRows() throws {
        let harness = try Harness(dashboard(incoming: false))
        try harness.tap("tab.transactions.1")
        try harness.tap("showMore")
        XCTAssertEqual(harness.runtime.value(of: "mode"), .string("outgoing"))
        XCTAssertEqual(harness.calls, [["starMonetization.loadMore", "outgoing"]])
    }

    func testWithdrawalUnlocksAndRoutesThePasswordResultAndErrors() throws {
        let harness = try Harness(dashboard(deadline: .int(120)))
        try harness.tap("withdraw")
        XCTAssertEqual(harness.runtime.value(of: "clockRunning"), .bool(true))
        XCTAssertTrue(harness.calls.isEmpty)
        harness.tick(110)
        try harness.tap("withdraw")
        XCTAssertTrue(harness.calls.isEmpty)
        harness.tick(111)
        XCTAssertEqual(harness.runtime.value(of: "clockRunning"), .bool(false))
        try harness.tap("withdraw")
        XCTAssertTrue(harness.runtime.handle("withdrawChecked", [.int(1500), .string("restricted")]))
        XCTAssertTrue(harness.runtime.handle("withdrawChecked", [.int(1500), .string("unavailable")]))
        XCTAssertTrue(harness.runtime.handle("withdrawChecked", [.int(1500), .string("password")]))
        XCTAssertTrue(harness.runtime.handle("withdrawalURL", [.string("https://fragment.com/withdraw")]))
        harness.publish(dashboard(canWithdraw: false))
        try harness.tap("withdraw")
        XCTAssertEqual(harness.calls, [
            ["starMonetization.withdraw", "withdrawChecked"],
            ["ui.info", "Monetization.Withdraw.Error.Text"],
            ["ui.info", "UnknownError"],
            ["starMonetization.withdrawPassword", "1500", "Monetization.Withdraw.EnterPassword.Title", "Monetization.Withdraw.EnterPassword.Text", "withdrawalURL"],
            ["navigate.link", "https://fragment.com/withdraw"],
        ])
    }

    func testAdsWaitsForTheURLAndFooterRoutesLinks() throws {
        let harness = try Harness(dashboard())
        try harness.tap("ads")
        XCTAssertTrue(harness.calls.isEmpty)
        harness.publish(dashboard(ads: .string("https://ads.telegram.org/")))
        try harness.tap("ads")
        XCTAssertTrue(harness.runtime.handle("link", [.string("https://telegram.org/tos/stars")]))
        XCTAssertEqual(harness.calls, [["navigate.link", "https://ads.telegram.org/"], ["navigate.link", "https://telegram.org/tos/stars"]])
    }

    func testOwnAccountEmptyBalanceAndCompletePagesGateActions() throws {
        func edited(_ value: Value, _ overrides: [String: Value]) -> Value {
            guard case var .record(fields) = value else { return value }
            for (key, override) in overrides { fields[key] = override }
            return .record(fields)
        }
        let harness = try Harness(edited(dashboard(), ["showAds": .bool(false), "availablePositive": .bool(false)]))
        XCTAssertNil(harness.row("ads"))
        try harness.tap("withdraw")

        try harness.tap("tab.transactions.1")
        XCTAssertEqual(harness.runtime.value(of: "mode"), .string("incoming"))
        XCTAssertNil(harness.row("showMore"))

        harness.publish(dashboard(loading: true))
        try harness.tap("tab.transactions.2")
        XCTAssertEqual(harness.runtime.value(of: "mode"), .string("outgoing"))
        XCTAssertTrue(harness.runtime.handle("open", [.string("showMore")]))

        harness.publish(dashboard(incoming: false, outgoing: false))
        XCTAssertNil(harness.row("tab.transactions.0"))
        XCTAssertTrue(harness.calls.isEmpty)
    }

    func testBalanceButtonsShareWidthAndCardsStopGrowingAt600Points() throws {
        let harness = try Harness(dashboard(ads: .string("https://ads.telegram.org/")))
        LayoutEngine(measurer: FixedMeasurer()).layout(harness.runtime.root, in: CGSize(width: 800, height: 700))
        let withdraw = try XCTUnwrap(harness.row("withdraw"))
        let ads = try XCTUnwrap(harness.row("ads"))
        XCTAssertEqual(withdraw.frame.width, 281)
        XCTAssertEqual(ads.frame.width, 281)
        XCTAssertEqual(ads.frame.minX - withdraw.frame.maxX, 10)
        XCTAssertEqual(try XCTUnwrap(harness.row("transaction.received")).frame.width, 600)
    }

    private func chart(_ state: String) -> Value {
        .record(["id": .string("revenue"), "state": .string(state), "source": .string(state == "empty" ? "" : "chart:revenue#1")])
    }

    func testShowsTheRevenueChartAndHidesAnEmptyOne() throws {
        let harness = try Harness(dashboard(chart: chart("chart")))
        XCTAssertNotNil(harness.row("revenueChart"))
        harness.publish(dashboard(chart: chart("empty")))
        XCTAssertNil(harness.row("revenueChart"))
        harness.publish(dashboard())
        XCTAssertNil(harness.row("revenueChart"))
    }
}
