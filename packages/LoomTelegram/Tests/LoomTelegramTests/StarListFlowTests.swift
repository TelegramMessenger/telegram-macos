import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StarListFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the close button in the floating header closes the modal; the floating title and backdrop fade in after scrolling more than one viewport height",
        "buyMore: Stars opens another top-up list (starsList.buyMore); TON opens the Fragment add-funds link",
        "giftStars opens the multi-recipient gift picker",
        "stats: Stars opens monetization statistics and closes the modal; TON starts the withdrawal flow and keeps the modal",
        "the withdrawal destination modal: Gram Wallet or Fragment, the primary button pushes the password prompt for the choice (starsList.withdrawTo)",
        "openAffiliate closes the modal, then opens the affiliate program",
        "the All, Incoming and Outgoing filter switches the transaction list and its empty text; the withdrawing footer hides on Incoming",
        "loadMoreTransactions and loadMoreSubscriptions load the next pages",
        "openTransaction and openSubscription open their detail modals from the tapped row",
        "show more reveals the hidden top-up options; a purchase source lists only options covering the missing amount",
        "buy starts the purchase of the tapped option; a completed purchase closes the modal",
        "the header link opens Recommended Mini Apps for a gift and the link otherwise; the terms link opens the link",
    ]

    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func node(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func variableBlur(in runtime: LoomRuntime) -> LoomRecord? {
        elements(runtime) { !$0.style.backdrop.isNull }.lazy.compactMap { element in
            guard case let .record(material) = element.style.backdrop else { return nil }
            return material
        }.first { $0["material"] == .string("variableBlur") }
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let element = node(runtime, id) else { return [] }
        var out: [String] = []
        func visit(_ e: Element) {
            if e.kind == .text {
                if let spans = e.style.spans.asList, !spans.isEmpty {
                    out.append(spans.compactMap { item -> String? in
                        guard case let .record(fields) = item else { return nil }
                        return fields["text"]?.asString
                    }.joined())
                } else {
                    out.append(e.style.text)
                }
            }
            e.children.forEach(visit)
        }
        visit(element)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(node(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func selectTransactionTab(_ runtime: LoomRuntime, _ index: Int) throws {
        let tabs = try XCTUnwrap(node(runtime, "tx-tabs"))
        runtime.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(index)])
        _ = runtime.flush()
    }

    private final class Calls {
        var list: [String] = []
        var updateScrolled: ((Value) -> Void)?
    }

    private func makeLibraries(_ calls: Calls, data: Value) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("format.number") { args in
            let n = args.first?.asInt ?? 0
            return .string("\(n)")
        }
        libraries.implementSource("starsList.data") { _, _, update in
            update(data)
            return {}
        }
        libraries.implementSource("starsList.scrolled") { _, _, update in
            calls.updateScrolled = update
            update(.bool(false))
            return {}
        }
        libraries.implementAction("starsList.buy") { args, _ in
            calls.list.append("buy \(args.first?.text ?? "")")
        }
        libraries.implementAction("starsList.buyMore") { _, _ in
            calls.list.append("buyMore")
        }
        libraries.implementAction("starsList.giftStars") { _, _ in
            calls.list.append("giftStars")
        }
        libraries.implementAction("starsList.openAffiliate") { _, _ in
            calls.list.append("openAffiliate")
        }
        libraries.implementAction("starsList.openStatsOrWithdraw") { _, _ in
            calls.list.append("openStatsOrWithdraw")
        }
        libraries.implementAction("starsList.withdrawTo") { args, _ in
            calls.list.append("withdrawTo \(args.first?.text ?? "")")
        }
        libraries.implementAction("starsList.openTransaction") { args, _ in
            calls.list.append("openTransaction \(args.map(\.text).joined(separator: " "))")
        }
        libraries.implementAction("starsList.openSubscription") { args, _ in
            calls.list.append("openSubscription \(args.map(\.text).joined(separator: " "))")
        }
        libraries.implementAction("starsList.loadMoreTransactions") { _, _ in
            calls.list.append("loadMoreTransactions")
        }
        libraries.implementAction("starsList.loadMoreSubscriptions") { _, _ in
            calls.list.append("loadMoreSubscriptions")
        }
        libraries.implementAction("starsList.openRecommendedApps") { _, _ in
            calls.list.append("openRecommendedApps")
        }
        libraries.implementAction("navigate.link") { args, _ in
            calls.list.append("link \(args.first?.text ?? "")")
        }
        libraries.implementAction("ui.done") { _, _ in
            calls.list.append("done")
        }
        return libraries
    }

    private func makeData(
        ready: Bool = true,
        blurEnabled: Bool = false,
        currency: String = "stars",
        source: String = "account",
        suffix: String = "",
        requested: Int? = nil,
        peerTitle: String = "",
        giftAvatar: String = "",
        scene: String = "starsList:scene:star",
        balance: Int = 1000,
        balanceText: String = "1,000",
        balanceHeaderText: String = "1,000",
        balanceInfo: String = "",
        showTopUp: Bool = true,
        canWithdraw: Bool = false,
        walletWithdrawalAvailable: Bool = false,
        walletWithdrawalText: String = "",
        affiliateEnabled: Bool = false,
        hasRevenueStats: Bool = false,
        overviewAvailable: Value = .null,
        overviewTotal: Value = .null,
        options: [Value]? = nil,
        subscriptions: [Value] = [],
        transactions: [Value] = [],
        isLoading: Bool = false,
        canLoadMoreSubscriptions: Bool = false,
        canLoadMoreTransactions: Bool = false
    ) -> Value {
        .record([
            "ready": .bool(ready),
            "blurEnabled": .bool(blurEnabled),
            "currency": .string(currency),
            "source": .string(source),
            "suffix": .string(suffix),
            "requested": requested.map { .int($0) } ?? .null,
            "peerTitle": .string(peerTitle),
            "giftAvatar": .string(giftAvatar),
            "scene": .string(scene),
            "balance": .int(balance),
            "balanceText": .string(balanceText),
            "balanceHeaderText": .string(balanceHeaderText),
            "balanceInfo": .string(balanceInfo),
            "showTopUp": .bool(showTopUp),
            "canWithdraw": .bool(canWithdraw),
            "walletWithdrawalAvailable": .bool(walletWithdrawalAvailable),
            "walletWithdrawalText": .string(walletWithdrawalText),
            "affiliateEnabled": .bool(affiliateEnabled),
            "hasRevenueStats": .bool(hasRevenueStats),
            "overviewAvailable": overviewAvailable,
            "overviewTotal": overviewTotal,
            "options": options.map { .list($0) } ?? .null,
            "subscriptions": .list(subscriptions),
            "transactions": .list(transactions),
            "isLoading": .bool(isLoading),
            "canLoadMoreSubscriptions": .bool(canLoadMoreSubscriptions),
            "canLoadMoreTransactions": .bool(canLoadMoreTransactions),
        ])
    }

    private func option(_ amount: Int, price: String = "$1.99") -> Value {
        .record([
            "id": .string("\(amount)"),
            "amount": .int(amount),
            "formattedPrice": .string(price),
        ])
    }

    private func subscription(key: String, title: String, status: String = "active", amount: String = "100", productTitle: String = "") -> Value {
        .record([
            "key": .string(key),
            "avatar": .string("peer:1"),
            "title": .string(title),
            "productTitle": .string(productTitle),
            "productPhoto": .string(""),
            "status": .string(status),
            "amount": .string(amount),
            "renewDate": .string("Dec 1, 2026"),
        ])
    }

    private func transaction(key: String, incoming: Bool, currency: String = "stars", title: String, desc: String = "", amountText: String, thumbKind: String = "icon") -> Value {
        .record([
            "key": .string(key),
            "incoming": .bool(incoming),
            "negative": .bool(amountText.hasPrefix("-")),
            "currency": .string(currency),
            "title": .string(title),
            "desc": .string(desc),
            "date": .string("Nov 21, 2026"),
            "amountText": .string(amountText),
            "spokenAmount": .string(amountText),
            "thumbKind": .string(thumbKind),
            "thumb": .string(thumbKind == "media" ? "media:paid" : "icon.starTxStars"),
            "previewSticker": .string(""),
        ])
    }

    private func overview(whole: String, decimal: String, usdWhole: String, usdDecimal: String) -> Value {
        .record([
            "whole": .string(whole),
            "decimal": .string(decimal),
            "usdWhole": .string(usdWhole),
            "usdDecimal": .string(usdDecimal),
            "spoken": .string("\(whole)\(decimal) TON"),
        ])
    }

    private func listScreen(_ calls: Calls, data: Value) throws -> LoomRuntime {
        let libraries = makeLibraries(calls, data: data)
        let doc = try Document(data: LoomCompiler.compile(try source("stars.list"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["width"], .int(360))
        XCTAssertEqual(doc.meta["height"], .int(300))
        XCTAssertEqual(doc.meta["analytics"], .string("stars.balance"))
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testLoadingStateShowsSpinnerAndDismisses() throws {
        let calls = Calls()
        let runtime = try listScreen(calls, data: makeData(ready: false))
        XCTAssertNotNil(node(runtime, "loading"))
        XCTAssertNil(node(runtime, "header"))
        XCTAssertNil(variableBlur(in: runtime))
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.list, ["done"])
    }

    func testStarsAccountFlowBalanceAffiliateSubscriptionsAndTransactions() throws {
        let calls = Calls()
        let data = makeData(
            currency: "stars",
            source: "account",
            balance: 1250,
            balanceText: "1,250",
            canWithdraw: true,
            affiliateEnabled: true,
            subscriptions: [
                subscription(key: "10_s1", title: "Alpha Channel", status: "active", amount: "250"),
                subscription(key: "20_s2", title: "Beta Bot", status: "cancelled", amount: "50", productTitle: "Pro Plan"),
            ],
            transactions: [
                transaction(key: "t1_in", incoming: true, title: "App Store", desc: "Stars Top-Up", amountText: "500"),
                transaction(key: "t2_out", incoming: false, title: "Alice", desc: "Gift", amountText: "-100"),
            ],
            canLoadMoreSubscriptions: true,
            canLoadMoreTransactions: true
        )
        let runtime = try listScreen(calls, data: data)
        XCTAssertNil(node(runtime, "header-balance"))
        XCTAssertEqual(texts(runtime, "balance-amount"), ["1,250"])
        XCTAssertNotNil(node(runtime, "gift-stars"))
        XCTAssertNotNil(node(runtime, "affiliate"))
        XCTAssertNotNil(node(runtime, "sub.10_s1"))
        XCTAssertNotNil(node(runtime, "sub.20_s2"))
        XCTAssertNotNil(node(runtime, "tx.t1_in"))
        XCTAssertNotNil(node(runtime, "tx.t2_out"))
        let tabs = try XCTUnwrap(node(runtime, "tx-tabs"))
        XCTAssertEqual(tabs.kind, .segments)
        XCTAssertTrue(tabs.style.overlapping)
        XCTAssertEqual(tabs.style.steps.asList?.map(\.text), [
            "Star.List.Transactions.All",
            "Star.List.Transactions.Incoming",
            "Star.List.Transactions.Outgoing",
        ])

        try tap(runtime, "balance-action")
        try tap(runtime, "balance-withdraw")
        try tap(runtime, "gift-stars")
        try tap(runtime, "affiliate")
        try tap(runtime, "sub.10_s1")
        try tap(runtime, "subs-more")
        try tap(runtime, "tx.t1_in")
        try tap(runtime, "tx-more")

        XCTAssertEqual(calls.list, [
            "buyMore",
            "openStatsOrWithdraw",
            "done",
            "giftStars",
            "done",
            "openAffiliate",
            "openSubscription 10_s1 sub.10_s1",
            "loadMoreSubscriptions",
            "openTransaction t1_in tx.t1_in",
            "loadMoreTransactions",
        ])

        try selectTransactionTab(runtime, 1)
        XCTAssertEqual(runtime.value(of: "transactionMode"), .int(1))
        XCTAssertEqual(node(runtime, "tx-tabs")?.style.value, 1)
        XCTAssertNotNil(node(runtime, "tx.t1_in"))
        XCTAssertNil(node(runtime, "tx.t2_out"))

        try selectTransactionTab(runtime, 2)
        XCTAssertEqual(runtime.value(of: "transactionMode"), .int(2))
        XCTAssertNil(node(runtime, "tx.t1_in"))
        XCTAssertNotNil(node(runtime, "tx.t2_out"))
    }

    func testEmptyFilteredTransactionsShowsModeEmptyText() throws {
        let calls = Calls()
        let data = makeData(
            currency: "stars",
            source: "account",
            transactions: [
                transaction(key: "t1_out", incoming: false, title: "Alice", amountText: "-50"),
            ]
        )
        let runtime = try listScreen(calls, data: data)
        XCTAssertNil(node(runtime, "tx-empty"))
        try selectTransactionTab(runtime, 1)
        XCTAssertEqual(texts(runtime, "tx-empty"), ["Star.List.Transactions.Empty.Incoming"])
    }

    func testFractionalAmountUsesPositiveStyleAndPaidMediaPreventsCapture() throws {
        let runtime = try listScreen(Calls(), data: makeData(currency: "ton", transactions: [
            transaction(key: "fractional", incoming: false, currency: "ton", title: "Alice", amountText: "0.5", thumbKind: "media"),
            transaction(key: "negative", incoming: false, currency: "ton", title: "Bob", amountText: "-5"),
        ]))

        XCTAssertEqual(elements(runtime) { $0.kind == .text && $0.style.text == "+0.5" }.first?.style.foreground, .token("green"))
        XCTAssertEqual(elements(runtime) { $0.kind == .text && $0.style.text == "-5" }.first?.style.foreground, .token("red"))
        let thumbnails = elements(runtime) { $0.kind == .image && ["media:paid", "icon.starTxStars"].contains($0.style.image) }
        XCTAssertEqual(thumbnails.map(\.style.preventsCapture), [true, false])

        try selectTransactionTab(runtime, 1)
        XCTAssertNil(node(runtime, "tx.fractional"))
        try selectTransactionTab(runtime, 2)
        XCTAssertNotNil(node(runtime, "tx.fractional"))
    }

    func testTonAccountOverviewWithdrawalAndLinks() throws {
        let calls = Calls()
        let data = makeData(
            currency: "ton",
            source: "account",
            scene: "starsList:scene:ton",
            balance: 15_000_000_000,
            balanceText: "15",
            balanceInfo: "~45$",
            canWithdraw: true,
            walletWithdrawalAvailable: false,
            walletWithdrawalText: "10",
            affiliateEnabled: true,
            hasRevenueStats: true,
            overviewAvailable: overview(whole: "15", decimal: ".0", usdWhole: "$45", usdDecimal: ".00"),
            overviewTotal: overview(whole: "120", decimal: ".5", usdWhole: "$361", usdDecimal: ".50"),
            transactions: [
                transaction(key: "ton1", incoming: false, currency: "ton", title: "Fragment", amountText: "-5"),
            ]
        )
        let runtime = try listScreen(calls, data: data)
        XCTAssertNotNil(node(runtime, "overview-available"))
        XCTAssertNotNil(node(runtime, "overview-total"))
        XCTAssertNotNil(node(runtime, "withdraw-footer"))
        XCTAssertNotNil(node(runtime, "withdrawing-footer"))
        XCTAssertNil(node(runtime, "gift-stars"))
        XCTAssertNil(node(runtime, "affiliate"))

        try tap(runtime, "balance-action")
        try tap(runtime, "balance-withdraw")
        runtime.handle("link", [.string("telegram.org")])
        runtime.handle("link", [.string("https://fragment.com")])

        XCTAssertEqual(calls.list, [
            "link https://Fragment.Ton.AddFunds.Link",
            "openStatsOrWithdraw",
            "link https://telegram.org",
            "link https://fragment.com",
        ])

        try selectTransactionTab(runtime, 1)
        XCTAssertNil(node(runtime, "withdrawing-footer"))
        try selectTransactionTab(runtime, 2)
        XCTAssertNotNil(node(runtime, "withdrawing-footer"))
    }

    func testBuyShowMorePurchaseFilteringAndPurchasedEvent() throws {
        let calls = Calls()
        let allOptions = [
            option(15, price: "$0.30"),
            option(50, price: "$0.99"),
            option(75, price: "$1.49"),
            option(100, price: "$1.99"),
            option(250, price: "$4.99"),
            option(500, price: "$9.99"),
            option(1000, price: "$19.99"),
            option(2500, price: "$49.99"),
        ]
        let runtime = try listScreen(calls, data: makeData(
            source: "buy",
            requested: 500,
            balance: 100,
            options: allOptions
        ))
        XCTAssertNotNil(node(runtime, "header-balance"))
        XCTAssertNotNil(node(runtime, "option.15"))
        XCTAssertNil(node(runtime, "option.50"))
        XCTAssertNil(node(runtime, "option.100"))
        XCTAssertNotNil(node(runtime, "show-more"))

        try tap(runtime, "show-more")
        XCTAssertEqual(runtime.value(of: "revealed"), .bool(true))
        XCTAssertNotNil(node(runtime, "option.50"))
        XCTAssertNotNil(node(runtime, "option.100"))
        XCTAssertNil(node(runtime, "show-more"))

        try tap(runtime, "option.250")
        runtime.handle("purchased")
        XCTAssertEqual(calls.list, ["buy 250", "done"])

        let purchaseCalls = Calls()
        let purchaseRuntime = try listScreen(purchaseCalls, data: makeData(
            source: "purchase",
            requested: 500,
            peerTitle: "Shop Bot",
            balance: 100,
            options: allOptions
        ))
        XCTAssertNil(node(purchaseRuntime, "option.15"))
        XCTAssertNil(node(purchaseRuntime, "option.250"))
        XCTAssertNotNil(node(purchaseRuntime, "option.500"))
        XCTAssertNotNil(node(purchaseRuntime, "option.1000"))
        XCTAssertNotNil(node(purchaseRuntime, "option.2500"))
        XCTAssertNil(node(purchaseRuntime, "show-more"))
    }

    func testGiftSourceShowsAvatarAndOpensRecommendedApps() throws {
        let calls = Calls()
        let runtime = try listScreen(calls, data: makeData(
            source: "gift",
            peerTitle: "Alice",
            giftAvatar: "peer:42",
            scene: "starsList:scene:gift",
            options: [option(100)]
        ))
        for id in ["gift-avatar", "header-title", "header-info"] {
            XCTAssertTrue(try XCTUnwrap(node(runtime, id)).style.aboveNatives, id)
        }
        let scene = try XCTUnwrap(elements(runtime) { $0.kind == .media && $0.style.image == "starsList:scene:gift" }.first)
        XCTAssertFalse(scene.style.aboveNatives)
        XCTAssertNil(node(runtime, "header-balance"))
        runtime.handle("headerLink", [.string("apps")])
        XCTAssertEqual(calls.list, ["openRecommendedApps"])

        let buyCalls = Calls()
        let buyRuntime = try listScreen(buyCalls, data: makeData(source: "buy", options: [option(100)]))
        buyRuntime.handle("headerLink", [.string("telegram.org/tos")])
        XCTAssertEqual(buyCalls.list, ["link https://telegram.org/tos"])
    }

    func testFloatingHeaderScrollAndReactionsTitle() throws {
        let calls = Calls()
        let runtime = try listScreen(calls, data: makeData(
            blurEnabled: true,
            source: "reactions",
            requested: 200,
            balance: 50,
            options: [option(150)]
        ))
        XCTAssertEqual(texts(runtime, "floating-title"), ["Star.List.TelegramStars"])
        XCTAssertEqual(node(runtime, "floating-title")?.style.opacity, 0)
        let backdrop = try XCTUnwrap(node(runtime, "floating-header-backdrop"))
        let material = try XCTUnwrap(variableBlur(in: runtime))
        XCTAssertEqual(material["blur"]?.asDouble, 1)
        XCTAssertEqual(material["edgeSize"]?.asDouble, 30)
        XCTAssertEqual(backdrop.style.opacity, 0)
        calls.updateScrolled?(.bool(true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "scrolled"), .bool(true))
        XCTAssertEqual(node(runtime, "floating-title")?.style.opacity, 1)
        XCTAssertEqual(backdrop.style.opacity, 1)
        calls.updateScrolled?(.bool(false))
        XCTAssertEqual(node(runtime, "floating-title")?.style.opacity, 0)
        XCTAssertEqual(backdrop.style.opacity, 0)
    }

    func testTonWithdrawalDestinationModalFlow() throws {
        let calls = Calls()
        let libraries = makeLibraries(calls, data: makeData())
        let doc = try Document(data: LoomCompiler.compile(try source("stars.ton_withdrawal_destination"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Fragment.Star.Withdraw"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(360))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: doc, initialState: ["amountText": .string("10.5")], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        let verticalSpacers = elements(runtime, { $0.kind == .spacer }).compactMap(\.style.height)
        XCTAssertEqual(verticalSpacers.first, 20)
        XCTAssertEqual(verticalSpacers.last, 10)
        XCTAssertEqual(runtime.value(of: "selected"), .string("wallet"))
        runtime.handle("primary")
        try tap(runtime, "fragment")
        XCTAssertEqual(runtime.value(of: "selected"), .string("fragment"))
        runtime.handle("primary")
        try tap(runtime, "wallet")
        XCTAssertEqual(runtime.value(of: "selected"), .string("wallet"))

        XCTAssertEqual(calls.list, [
            "withdrawTo wallet",
            "withdrawTo fragment",
        ])
    }
}
