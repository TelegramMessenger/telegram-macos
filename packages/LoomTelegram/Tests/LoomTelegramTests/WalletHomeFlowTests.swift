// Legacy behaviour (WalletController home, InputDataController in WalletModalController), each asserted below or in WalletHomeLoomSession:
// 1. A 400 pt modal titled Wallet.Controller.Money with the close X and the more button; analytics wallet; nothing shows before the wallet state loads; app trust (meta, before ready).
// 2. While the card is scrolled away (collapsed past 0.6, expanded under 0.5) the title shows the balance in GRAM and its fiat value (header slots; WalletHomeLoomSession.collapse).
// 3. The more menu: Currency (top currencies, then the rest by name, the current one checked) only for a ready wallet, Passcode & Touch ID, Keys & Backup, Connected Apps while any app is connected, How It Works; each opens its screen or sets the currency (menu).
// 4. Banners (Walt balance, TON earnings of at least 10 TON, previous wallets' balance) open the Walt on-ramp (cached url, else a session with progress, error alerts), earnings or keys and backup (banners).
// 5. The balance card (balance, fiat, account name, address; click receives) collapses with the scroll; the gram tooltip, the open intro and the collectables stage attach to it (card media; WalletHomeLoomMedia).
// 6. Add Funds and Send are enabled with a wallet address; Send also waits while signing access is being restored. Add Funds opens Receive; Send opens the send sheet, restores signing access, asks for the secret phrase, or says the wallet is still syncing (actions; WalletHomeLoomSession.openSend).
// 7. Protect Account (red) shows when Two-Step Verification is off and there are transactions; it opens the setup and confirms once a password is set (protect).
// 8. Setting Up shows while the wallet is created, empty or restoring (setting up).
// 9. Transactions/Collectibles tabs show with collectibles (or more to load); collectibles show the grid or Show More/loading, and the gift footer for gifts (tabs).
// 10. Transactions: each row opens the transaction (hidden chats' peers shown as addresses); Show More keeps loading; the small-transactions footer; near the end of the list more loads unless a request failed (transactions, scroll end).
// 11. No transactions: the three info paragraphs (zero fees with the daily gasless limit) and the terms with a link (empty).
// 12. Sent, received and moved collectibles reveal the transaction list; refreshes of 2FA and balances on appear; the tooltip hides on disappear (WalletHomeLoomSession, legacy code). The pending-transfer flight is E-178 (notes/polish/S-081.md).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletHomeFlowTests: XCTestCase {
    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var pushStaking: ((Value) -> Void)?
        var collapse: ((Value) -> Void)?
        var menuItems: Value = .null
        let libraries = LoomTelegramLibraries.registry()

        init(_ home: Value?) {
            libraries.implementSource("walletHome.state") { [unowned self] _, _, update in
                self.push = update
                if let home { update(home) }
                return {}
            }
            libraries.implementSource("walletStaking.state") { [unowned self] _, _, update in
                self.pushStaking = update
                update(.null)
                return {}
            }
            libraries.implementSource("walletHome.shimmer") { _, _, update in
                update(.bool(false))
                return {}
            }
            libraries.implementSource("walletHome.cardCollapsed") { [unowned self] _, _, update in
                self.collapse = update
                update(false)
                return {}
            }
            libraries.implement("walletHome.menu") { _ in
                let codes = ["USD", "EUR", "RUB", "CNY", "AED"]
                return .record(["phase": "wallet", "selectedCurrency": "USD", "hasConnectedApps": true,
                                "currencies": .list(codes.map { .record(["code": .string($0), "name": .string($0)]) })])
            }
            for name in ["receive", "send", "loadMore", "loadMoreIfNeeded", "showMoreTransactions", "openAccountProtection", "openPasscode", "openSettings", "openConnectedApps", "openInfo"] {
                libraries.implementAction("walletHome." + name) { [unowned self] _, _ in self.calls.append(name) }
            }
            for name in ["openTransaction", "openStaking", "selectTab", "openBanner", "setCurrency"] {
                libraries.implementAction("walletHome." + name) { [unowned self] args, _ in self.calls.append(([name] + args.map(\.text)).joined(separator: " ")) }
            }
            libraries.implementAction("wallet.openUrl") { [unowned self] args, _ in self.calls.append("url " + (args.first?.text ?? "")) }
            libraries.implementAction("ui.menu") { [unowned self] args, _ in
                self.calls.append("menu " + args[0].text)
                self.menuItems = args[1]
            }
        }
    }

    private func source() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.home.loom")
    }

    private func compileScreen(libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        let file = try source().standardizedFileURL.resolvingSymlinksInPath()
        return try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), prelude: LoomPrelude.telegram,
                                        libraries: libraries, trust: trust, modules: LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent()),
                                        sourceID: file.path)
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: compileScreen(libraries: h.libraries, trust: .app).encoded())
        h.libraries.implement("walletStaking.formatAmount") { args in
            guard let amount = args.first?.asInt else { return .string("") }
            return .string(String(amount / 1_000_000_000))
        }
        let strings = DefaultEnvironment(strings: [
            "Wallet.Staking.StakedAmount": "%@ staked",
            "Wallet.Staking.StakedReward": "+%1$@ (+%2$@) per year",
            "Wallet.Staking.UnlocksInBanner": "%1$@ unlocks in %2$@",
            "Wallet.Controller.ZeroFeesInfo_other": "Up to %d free transfers a day",
            "Wallet.Controller.SmallTransactionsHidden": "Transactions under %@ are hidden",
            "TonAmountFormat.Grams": "%@ GRAM",
            "Wallet.Staking.Withdrawal": "Staking Withdrawal",
            "Wallet.Staking.ReturningIn": "Returning in %@",
        ])
        let runtime = LoomRuntime(document: doc, environment: strings, lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(elements(runtime, { $0.style.id == id && $0.style.onTap != nil }).first, id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    private func tx(_ id: String, occurrence: Int = 0, failed: Bool = false, pending: Bool = false, animated: Bool = false) -> Value {
        let fx: Value = animated ? .record([
            "phase": .string("pending"), "since": .double(0), "doneAt": .double(0), "flight": .bool(false), "reduced": .bool(false), "moves": .bool(true),
            "collectible": .bool(false), "w": .double(360), "h": .double(68), "vOff": .double(19), "shift": .double(-23), "iconMidX": .double(337), "iconMidY": .double(16),
            "pendingX": .double(327.5), "pendingY": .double(34), "clockX": .double(40), "clockY": .double(40.5),
        ]) : .null
        return .record([
            "id": .string("tx_" + id + (occurrence == 0 ? "" : "#\(occurrence)")), "tx": .string(id), "title": .string("Alice " + id), "chip": .list([]), "chipScale": .double(0.82), "chipMuted": .bool(false),
            "subtitle": .string(failed ? "Failed" : "Transfer"), "subtitleLines": .int(1), "titleWidth": .double(200),
            "failed": .bool(failed), "pending": .bool(pending), "date": .string("12:30"), "sending": .string("Sending…"), "avatar": .string("peer:1"),
            "integral": .string("+1"), "fraction": .string(".5"), "amountColor": .string(failed ? "red" : "green"), "amountIcon": .string("walletHome:asset:Wallet_TransactionGram"), "iconSpacing": .double(3),
            "hasGiftCount": .bool(false), "giftCount": .string(""), "giftCountColor": .string("text"), "giftCountIcon": .string(""), "leadsWithGrams": .bool(false),
            "gift": .bool(false), "hasCollectible": .bool(false), "collectibleTitle": .string(""), "collectibleSubtitle": .string(""), "collectibleSubtitleLines": .int(1),
            "collectibleImage": .string(""), "chipWidth": .double(0), "chipHeight": .double(44),
            "accessibilityLabel": .string("Alice " + id), "accessibilityValue": .string("Transfer, 12:30"), "fx": fx,
        ])
    }

    private func home(hasBalances: Bool = false, hasAddress: Bool = true, resolving: Bool = false, twoStep: Bool? = nil, phase: String = "wallet", tab: String = "transactions", moreCollectibles: Bool = false, refreshing: Bool = false, grid: Bool = false, hasGift: Bool = false, transactions: [Value] = [], hasPendingEffects: Bool = false, canLoadMore: Bool = false, loadingMore: Bool = false) -> Value {
        .record([
            "ready": true, "phase": .string(phase), "balanceText": "12.5", "fiatText": "$40",
            "waltHasBalance": .bool(hasBalances), "earnings": .int(hasBalances ? 12_500_000_000 : 0), "earningsText": "12.5",
            "previousBalance": .int(hasBalances ? 3_000_000_000 : 0), "previousBalanceText": "3",
            "hasAddress": .bool(hasAddress), "resolvingSigningAccess": .bool(resolving), "accentLightness": .double(0.5),
            "hasTwoStepAuth": twoStep.map(Value.bool) ?? .null, "tab": .string(tab), "canLoadMoreCollectibles": .bool(moreCollectibles), "refreshingCollectibles": .bool(refreshing),
            "collectibles": .list(grid ? ["a", "b", "c", "d"] : []), "hasCollectibles": .bool(grid), "hasGifts": .bool(hasGift),
            "transactions": .list(transactions), "canLoadMore": .bool(canLoadMore), "loadingMore": .bool(loadingMore),
            "hasPendingEffects": .bool(hasPendingEffects),
            "transferStars": .list([.record(["a": .double(3), "v": .double(300), "s": .double(4), "l": .double(1), "d": .double(0.05), "p": .double(1), "t": .int(0)])]),
            "transferSheen": .record(["times": .list([.double(0), .double(1)]), "x": .list([.double(-0.25), .double(-0.25)]), "o": .list([.double(0), .double(0)])]),
            "minimumAmount": .string("0.01"), "freeTransfers": .int(3),
        ])
    }

    func testMetaAndNothingBeforeReady() throws {
        let h = Harness(nil)
        let doc = try Document(data: compileScreen(libraries: h.libraries, trust: .app).encoded())
        XCTAssertThrowsError(try compileScreen(libraries: h.libraries, trust: .user))
        XCTAssertEqual(doc.title, "Wallet.Controller.Money")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["width"], .int(400))
        XCTAssertEqual(doc.meta["analytics"], .string("wallet"))
        XCTAssertEqual(doc.meta["ready"], .string("home"))
        XCTAssertEqual(doc.meta["titleState"], .string("headerTitle"))
        XCTAssertEqual(doc.meta["subtitleState"], .string("headerSubtitle"))
        XCTAssertEqual(doc.meta["rightButton"], .string("bar"))
        XCTAssertEqual(doc.meta["scrollState"], .string("offset"))
        XCTAssertNil(doc.meta["scrollEndDistance"])
        let rt = try runtime(h)
        XCTAssertNil(element(rt, "card"))
        h.push?(home())
        XCTAssertNotNil(element(rt, "card"))
        XCTAssertEqual(element(rt, "card")?.style.image, "wallet.card")
    }

    func testStakingDeepLinkWaitsForHomeAndPoolAndOpensOnce() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        rt.set("opensStaking", true)
        XCTAssertTrue(rt.handle("willAppear"))
        XCTAssertTrue(h.calls.isEmpty)
        let pool: Value = .record(["balance": .int(40_000_000_000), "depositReserve": .int(1_000_000_000), "separator": ".",
            "info": .record(["staked": .int(100_000_000_000), "apr": .double(0.042), "halted": false, "depositsClosed": false,
                             "pending": .int(12_000_000_000), "closesAt": .int(1_800_000_000)]),
            "historyAt": .int(1_799_999_900)])
        h.pushStaking?(pool)
        _ = rt.flush()
        XCTAssertEqual(h.calls, ["openStaking position"])
        XCTAssertNotNil(element(rt, "staking"))
        XCTAssertTrue(rt.handle("willAppear"))
        XCTAssertEqual(h.calls.count, 1)
        try tap(rt, "stakingPayout")
        XCTAssertEqual(h.calls.last, "openStaking withdrawal 12000000000 1800000000 stakingPayout")
    }

    func testDisabledStakingDeepLinkDoesNotReopenWhenEnabled() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        rt.set("opensStaking", true)
        XCTAssertTrue(rt.handle("willAppear"))
        h.pushStaking?(["available": false])
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "opensStaking"), .bool(false))
        h.pushStaking?(["available": true, "info": ["staked": 0, "halted": false, "depositsClosed": false]])
        _ = rt.flush()
        XCTAssertEqual(h.calls, [])
    }

    func testWaitingWithdrawalShowsAmountBadgeAndCountdown() throws {
        guard case var .record(waiting) = tx("waiting") else { return XCTFail("Expected transaction fixture") }
        waiting["stakingAction"] = .int(2)
        waiting["rawAmount"] = .int(0)
        let h = Harness(home(transactions: [.record(waiting), tx("ordinary")]))
        let rt = try runtime(h)
        rt.set("stakingNow", .int(1_800_000_000))
        let close = 1_800_000_132
        h.pushStaking?(.record(["separator": ".", "withdrawals": ["waiting": .record(["amount": .int(12_000_000_000), "closesAt": .int(close)])]]))
        XCTAssertNotNil(element(rt, "tx_waiting_waitingBadge"))
        XCTAssertNil(element(rt, "tx_ordinary_waitingBadge"))
        XCTAssertTrue(texts(rt).contains("+12"))
        XCTAssertTrue(texts(rt).contains("Returning in 2:12"))
        XCTAssertEqual(element(rt, "tx_waiting")?.style.accessibilityValue.text, "Staking Withdrawal, +12 GRAM, Returning in 2:12")
        let ordinary = try XCTUnwrap(element(rt, "tx_ordinary"))
        rt.set("stakingNow", .int(1_800_000_001))
        XCTAssertTrue(texts(rt).contains("Returning in 2:11"))
        XCTAssertTrue(element(rt, "tx_ordinary") === ordinary)
        try tap(rt, "tx_waiting")
        XCTAssertEqual(h.calls.last, "openStaking withdrawal 12000000000 1800000132 tx_waiting")
        rt.set("stakingNow", .int(close))
        XCTAssertNil(element(rt, "tx_waiting_waitingBadge"))
        XCTAssertFalse(texts(rt).contains("+12"))
        XCTAssertFalse(texts(rt).contains("+0"))
        XCTAssertEqual(element(rt, "tx_waiting")?.style.accessibilityValue.text, "Staking Withdrawal, 12:30")
    }

    func testHeaderFollowsTheCollapsedBalance() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        XCTAssertEqual(rt.value(of: "headerTitle"), .string(""))
        h.collapse?(true)
        XCTAssertEqual(rt.value(of: "headerTitle"), .string("12.5 GRAM"))
        XCTAssertEqual(rt.value(of: "headerSubtitle"), .string("$40"))
        h.push?(home(phase: "restoring"))
        XCTAssertEqual(rt.value(of: "headerTitle"), .string(""))
        h.push?(home())
        XCTAssertEqual(rt.value(of: "headerTitle"), .string("12.5 GRAM"))
        h.collapse?(false)
        XCTAssertEqual(rt.value(of: "headerTitle"), .string(""))
        XCTAssertEqual(rt.value(of: "headerSubtitle"), .string(""))
    }

    func testMenuOpensEachScreenAndSetsTheCurrency() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        XCTAssertTrue(rt.handle("rightButton"))
        XCTAssertEqual(h.calls, ["menu menuPicked"])
        XCTAssertEqual(LoomMenuItem.parse(h.menuItems).count, 6)
        for id in ["currency:EUR", "passcode", "keys", "apps", "info"] {
            XCTAssertTrue(rt.handle("menuPicked", [.string(id)]))
        }
        XCTAssertEqual(h.calls, ["menu menuPicked", "setCurrency EUR", "openPasscode", "openSettings", "openConnectedApps", "openInfo"])
    }

    func testBannersActionsProtectAndSettingUp() throws {
        let h = Harness(home(hasBalances: true, resolving: true, twoStep: false, phase: "creating", transactions: [tx("1")]))
        let rt = try runtime(h)
        XCTAssertTrue(texts(rt).contains("12.5"))
        for id in ["walt", "earnings", "previousWallets"] { try tap(rt, "banner_" + id) }
        XCTAssertEqual(element(rt, "actions")?.style.image, "")
        XCTAssertEqual(element(rt, "actionReceive")?.style.height, 44)
        XCTAssertEqual(element(rt, "actionSend")?.style.height, 44)
        XCTAssertEqual(element(rt, "actionReceive")?.style.disabled, false)
        XCTAssertEqual(element(rt, "actionSend")?.style.disabled, true)
        try tap(rt, "protect")
        let protectIcon = try XCTUnwrap(elements(rt, { $0.kind == .image && $0.style.image == "walletHome:asset:Wallet_AccountProtection" }).first)
        XCTAssertEqual(protectIcon.style.width, 24)
        XCTAssertEqual(protectIcon.style.height, 24)
        XCTAssertTrue(texts(rt).contains("Wallet.Controller.ProtectAccount"))
        XCTAssertTrue(texts(rt).contains("Wallet.Controller.SettingUp"))
        h.push?(home())
        XCTAssertEqual(element(rt, "actionSend")?.style.disabled, false)
        XCTAssertNil(element(rt, "protect"))
        XCTAssertFalse(texts(rt).contains("Wallet.Controller.SettingUp"))
        h.push?(home(hasAddress: false))
        XCTAssertEqual(element(rt, "actionReceive")?.style.disabled, true)
        XCTAssertEqual(element(rt, "actionSend")?.style.disabled, true)
        XCTAssertEqual(h.calls, ["openBanner walt", "openBanner earnings", "openBanner previousWallets", "openAccountProtection"])
    }

    func testTabsCollectiblesAndLoadMore() throws {
        let h = Harness(home(tab: "collectibles", moreCollectibles: true))
        let rt = try runtime(h)
        XCTAssertNotNil(element(rt, "tabs"))
        XCTAssertNil(element(rt, "collectibles"))
        try tap(rt, "loadMoreCollectibles")
        XCTAssertTrue(texts(rt).contains("Wallet.LoadMoreRowItem.ShowMore"))
        h.push?(home(tab: "collectibles", moreCollectibles: true, refreshing: true))
        XCTAssertFalse(texts(rt).contains("Wallet.LoadMoreRowItem.ShowMore"), "loading shows the spinner")
        h.push?(home(tab: "collectibles", grid: true, hasGift: true))
        XCTAssertEqual(element(rt, "collectible_a")?.style.image, "wallet.collectible:a")
        XCTAssertEqual(element(rt, "collectible_a")?.style.width, 113)
        XCTAssertEqual(element(rt, "collectible_a")?.style.height, 113)
        XCTAssertEqual(element(rt, "collectible_d")?.style.image, "wallet.collectible:d")
        XCTAssertTrue(texts(rt).contains("Wallet.Controller.StickerGridFooter"))
        let tabs = try XCTUnwrap(element(rt, "tabs"))
        rt.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(0)])
        _ = rt.flush()
        XCTAssertEqual(h.calls, ["loadMore", "selectTab transactions"])
        h.push?(home(transactions: [tx("1")]))
        XCTAssertNil(element(rt, "tabs"), "no collectibles, no tabs")
    }

    func testTransactionsOpenLoadMoreAndFooter() throws {
        let h = Harness(home(transactions: [tx("1"), tx("2", failed: true), tx("2", occurrence: 1), tx("3", pending: true)], canLoadMore: true))
        let rt = try runtime(h)
        XCTAssertTrue(texts(rt).contains("Alice 1"))
        XCTAssertTrue(texts(rt).contains("Failed"))
        XCTAssertTrue(texts(rt).contains("Transactions under 0.01 GRAM are hidden"))
        try tap(rt, "tx_2")
        try tap(rt, "tx_2#1")
        try tap(rt, "loadMore")
        XCTAssertTrue(rt.handle("loadMore", [.string("list")]))
        h.push?(home(transactions: [tx("1")], canLoadMore: true, loadingMore: true))
        XCTAssertFalse(texts(rt).contains("Wallet.LoadMoreRowItem.ShowMore"))
        h.push?(home(transactions: [tx("1")], canLoadMore: false))
        XCTAssertNil(element(rt, "loadMore"))
        XCTAssertEqual(h.calls, ["openTransaction 2 tx_2", "openTransaction 2 tx_2#1", "showMoreTransactions", "loadMoreIfNeeded"])
    }

    func testEmptyWalletShowsInfoAndTerms() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        let all = texts(rt)
        XCTAssertTrue(all.contains("Wallet.Controller.InstantTransfers"))
        XCTAssertTrue(all.contains("Up to 3 free transfers a day"))
        XCTAssertTrue(all.contains("Wallet.Controller.BlockchainVerified"))
        XCTAssertTrue(rt.handle("link", [.string("https://telegram.org/tos")]))
        XCTAssertEqual(h.calls, ["url https://telegram.org/tos"])
    }

    func testAddFundsAndSendCallTheirActions() throws {
        let h = Harness(home())
        let rt = try runtime(h)
        try tap(rt, "actionReceive")
        try tap(rt, "actionSend")
        XCTAssertEqual(h.calls, ["receive", "send"])
    }

    func testCompletedTransferRendersEveryStar() throws {
        guard case var .record(transaction) = tx("1", animated: true),
              case var .record(effect) = transaction["fx"] else {
            return XCTFail("Expected an animated transfer fixture")
        }
        effect["phase"] = "finishing"
        transaction["fx"] = .record(effect)
        guard case var .record(state) = home(transactions: [.record(transaction)], hasPendingEffects: true),
              let star = state["transferStars"]?.asList?.first else {
            return XCTFail("Expected a wallet star fixture")
        }
        state["transferStars"] = .list(Array(repeating: star, count: 34))
        let harness = Harness(.record(state))
        let runtime = try runtime(harness)
        XCTAssertEqual(elements(runtime, { $0.style.image.hasPrefix("wallet.star.") }).count, 34)
    }

    func testPendingEffectAnimatesOnlyItsTransactionUntilCompletion() throws {
        let h = Harness(home(transactions: [tx("1", animated: true), tx("1", occurrence: 1)], hasPendingEffects: true))
        let rt = try runtime(h)
        XCTAssertEqual(element(rt, "tx_1")?.style.height, 68)
        XCTAssertNotNil(element(rt, "tx_1")?.style.onTap)
        XCTAssertEqual(elements(rt, { $0.style.image == "wallet.transfer:1" }).count, 1)
        XCTAssertNotNil(element(rt, "tx_1#1")?.style.onTap)
        XCTAssertTrue(texts(rt).contains("Sending…"))

        h.push?(home(transactions: [tx("1"), tx("1", occurrence: 1)]))
        XCTAssertNotNil(element(rt, "tx_1")?.style.onTap)
        XCTAssertTrue(elements(rt, { $0.style.image == "wallet.transfer:1" }).isEmpty)
        XCTAssertFalse(texts(rt).contains("Sending…"))
    }
}
