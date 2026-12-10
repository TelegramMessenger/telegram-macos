import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-072), WalletTransactionController.swift before this commit; each asserted below or in WalletUITests:
// 1. Transaction details: title per subject (Transaction, Confirmation, on-chain gift action, none under the collectible header), amount hero, comment, details table (testTransactionDetails…, testKeyChange…).
// 2. Details rows: tapping a peer closes all modals and opens the chat; the Send pill sends to the counterparty; an address copies; the fee "?" shows the network fee alert (testTransactionDetails…).
// 3. The header menu offers View in Explorer (transaction hash, else the submitted transfer's) and What Is Gram (TON, no collectible, no gift receipt), and opens nothing when both are absent; the menu is hidden in previews (testTransactionDetails…, testButtonsMenuAndGuards).
// 4. The What's Gram link opens the wallet info (testTransactionDetails…); gift receipts hide it (testKeyChange…).
// 5. Opening a transaction decrypts its comment when asked, otherwise checks the first-incoming-transfer suggestion (onAppear, testTransactionDetails…; walletTransactionOpenActions in WalletUITests).
// 6. An encrypted comment is a spoiler that decrypts on tap; a long comment collapses with Show More (testCommentSpoiler…).
// 7. Key-update transactions show the key header instead of the amount (testKeyChange…).
// 8. Collectibles show the hero with the collection link (testKeyChange…).
// 9. Previews focus the comment field, filter and save the comment, toggle encryption only while the lock is enabled, and Send or Return submits; Return in the comment field submits (testPreviewComment…, testButtonsMenuAndGuards).
// 10. The primary button follows the record: Send <amount>/Send Collectible enabled only when ready and the wallet can sign, OK once terminal; on a transaction OK, or Open My Money from a chat, which closes and opens the wallet (testButtonsMenuAndGuards, testTransactionDetails…).
// 11. Prepare, comment session, submit, confirmation, errors, decryption and the discard of an unsent prepared transfer on close moved unchanged into WalletTransactionLoomFlow (WalletUI); the pure helpers keep their WalletUITests.
// 12. A collectible preview's comment is a plain field (no encryption lock): it is filtered and saved, and Return sends (testCollectiblePreviewCommentAndExplorerOnlyMenu).
// 13. A transaction without TON What Is Gram (collectible or USDT) offers only View in Explorer (testCollectiblePreviewCommentAndExplorerOnlyMenu).

final class WalletTransactionFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.transaction.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, "onTap on \(id)"), on: element)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var initial: Value
        var lastMenuItems: [Value] = []
        var heroCalls: [[Value]] = []
        let libraries = LoomTelegramLibraries.registry()

        init(_ initial: Value) {
            self.initial = initial
            libraries.implementSource("walletTransaction.state") { [unowned self] _, _, update in
                self.push = update
                update(self.initial)
                return {}
            }
            libraries.implement("walletAmount.hero") { [unowned self] args in
                self.heroCalls.append(args)
                return .record(["hero": .string("diamond"), "pending": .bool(false), "amount": .list([.record(["text": .string("10")])]), "amountFontSize": .double(48), "amountMax": .double(300), "amountY": .double(74), "fiat": .string(""), "fiatY": .double(0), "status": .string(""), "statusColor": .string("accent"), "height": .double(140), "label": .string("10 GRAM"), "value": .string("")])
            }
            libraries.implement("walletStaking.formatAmount") { _ in .string("0.025") }
            libraries.implement("walletStaking.formatFeeFiat") { _ in .string("$0.0145") }
            libraries.implement("walletDetails.table") { args in
                let rows = args.first?.asList?.map { value -> Value in
                    guard case var .record(row) = value else { return value }
                    row["height"] = .int(40)
                    row["valueMax"] = .int(160)
                    row["showAction"] = .bool(row["action"]?.text.isEmpty == false)
                    row["tap"] = .bool(row["clickKind"]?.text.isEmpty == false)
                    return .record(row)
                } ?? []
                return .record(["rows": .list(rows), "column": .int(88), "spoken": .string("")])
            }
            libraries.implementAction("walletIntro.begin") { [unowned self] _, _ in
                self.calls.append("beginIntro")
            }
            libraries.implementSource("walletHero.artwork") { _, _, update in
                update(.record(["rev": 1, "gift": true, "styled": true, "tint": "#267cde", "pill": "#1e61ac"]))
                return {}
            }
            libraries.implement("walletHero.titleParts") { args in
                .record(["prefix": args.first ?? "", "suffix": ""])
            }
            libraries.implement("walletHero.textMetrics") { _ in
                .record(["scale": 2, "titleHeight": 24, "subtitleTextHeight": 14])
            }
            libraries.implement("walletTransaction.filterComment") { args in
                let text = args.first?.text ?? ""
                return .string(String(text.prefix(12)))
            }
            libraries.implementAction("walletTransaction.onAppear") { [unowned self] _, _ in
                self.calls.append("onAppear")
            }
            libraries.implementAction("walletTransaction.send") { [unowned self] _, _ in
                self.calls.append("send")
            }
            libraries.implementAction("walletTransaction.openWallet") { [unowned self] _, _ in
                self.calls.append("openWallet")
            }
            libraries.implementAction("walletTransaction.updateComment") { [unowned self] args, _ in
                self.calls.append("updateComment \(args.first?.text ?? "")")
            }
            libraries.implementAction("walletTransaction.toggleEncryptComment") { [unowned self] _, _ in
                self.calls.append("toggleEncryptComment")
            }
            libraries.implementAction("walletTransaction.decryptComment") { [unowned self] _, _ in
                self.calls.append("decryptComment")
            }
            libraries.implementAction("walletTransaction.copyAddress") { [unowned self] args, _ in
                self.calls.append("copyAddress \(args.first?.text ?? "")")
            }
            libraries.implementAction("walletTransaction.openChat") { [unowned self] args, _ in
                self.calls.append("openChat \(args.first?.text ?? "")")
            }
            libraries.implementAction("walletTransaction.sendToCounterparty") { [unowned self] args, _ in
                self.calls.append("sendToCounterparty \(args[0].text) \(args[1].text)")
            }
            libraries.implementAction("walletTransaction.showFeeInfo") { [unowned self] _, _ in
                self.calls.append("showFeeInfo")
            }
            libraries.implementAction("walletTransaction.showWhatsGram") { [unowned self] args, _ in
                self.calls.append("showWhatsGram \(args.first?.isTruthy == true)")
            }
            libraries.implementAction("wallet.openUrl") { [unowned self] args, _ in
                self.calls.append("openUrl \(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.done") { [unowned self] _, _ in
                self.calls.append("done")
            }
            libraries.implementAction("ui.closeModals") { [unowned self] args, _ in
                self.calls.append("closeModals \(args.first?.isTruthy == true)")
            }
            libraries.implementAction("ui.focus") { [unowned self] args, _ in
                self.calls.append("focus \(args.first?.text ?? "")")
            }
            libraries.implementAction("ui.menu") { [unowned self] args, _ in
                if case let .list(items) = args[1] {
                    self.lastMenuItems = items
                }
                self.calls.append("menu \(args[0].text) \(self.lastMenuItems.count)")
            }
        }
    }

    private func baseRecord(_ overrides: [String: Value] = [:]) -> Value {
        var record: [String: Value] = [
            "ready": .bool(true),
            "isPreview": .bool(false),
            "isTerminal": .bool(false),
            "usesGiftReceipt": .bool(false),
            "usesCollectibleModalHeader": .bool(false),
            "isKeyChange": .bool(false),
            "modalBackground": .string("card"),
            "contentWidth": .int(360),
            "showsTopGap": .bool(true),
            "topGapHeight": .int(8),
            "heroCollectible": .null,
            "showsAmount": .bool(true),
            "amount": .record(["fields": .record(["amount": .string("12500000000"), "direction": .string("incoming"), "currency": .string("ton"), "fiat": .string("$31.25"), "pending": .bool(false), "failed": .bool(false), "showsHero": .bool(true)])]),
            "commentBubble": .null,
            "detailsGapHeight": .int(16),
            "detailsRows": .list([
                .record([
                    "id": .string("counterparty"),
                    "label": .string("Sender"),
                    "value": .string("Alice"),
                    "spans": .list([]),
                    "address": .bool(false),
                    "icon": .string(""),
                    "secondary": .string(""),
                    "valueColor": .string("accent"),
                    "clickKind": .string("chat"),
                    "clickArg": .string("42"),
                    "action": .string("send"),
                    "actionKind": .string("send"),
                    "actionPeerId": .string("42"),
                    "actionAddress": .string("UQADDR"),
                    "loading": .bool(false),
                ]),
                .record([
                    "id": .string("address"),
                    "label": .string("Address"),
                    "value": .string("UQADDR"),
                    "spans": .list([.record(["text": .string("UQAD DR"), "color": .string("text"), "mono": .bool(true)])]),
                    "address": .bool(true),
                    "icon": .string(""),
                    "secondary": .string(""),
                    "valueColor": .string("text"),
                    "clickKind": .string("copy"),
                    "clickArg": .string("UQADDR"),
                    "action": .string(""),
                    "actionKind": .string(""),
                    "actionPeerId": .string(""),
                    "actionAddress": .string(""),
                    "loading": .bool(false),
                ]),
                .record([
                    "id": .string("fee"),
                    "label": .string("Fee"),
                    "value": .string("Free (paid by Telegram)"),
                    "spans": .list([]),
                    "address": .bool(false),
                    "icon": .string("icon.walletTransactionGram"),
                    "secondary": .string(""),
                    "valueColor": .string("text"),
                    "clickKind": .string(""),
                    "clickArg": .string(""),
                    "action": .string("?"),
                    "actionKind": .string("feeInfo"),
                    "actionPeerId": .string(""),
                    "actionAddress": .string(""),
                    "loading": .bool(false),
                ]),
                .record([
                    "id": .string("date"),
                    "label": .string("Date"),
                    "value": .string("21 Nov at 14:30"),
                    "spans": .list([]),
                    "address": .bool(false),
                    "icon": .string(""),
                    "secondary": .string(""),
                    "valueColor": .string("text"),
                    "clickKind": .string(""),
                    "clickArg": .string(""),
                    "action": .string(""),
                    "actionKind": .string(""),
                    "actionPeerId": .string(""),
                    "actionAddress": .string(""),
                    "loading": .bool(false),
                ]),
            ]),
            "showsCommentInput": .bool(false),
            "hasCollectible": .bool(false),
            "comment": .string(""),
            "encryptComment": .bool(false),
            "lockEnabled": .bool(false),
            "footerGapHeight": .int(3),
            "showsWhatsGramLink": .bool(true),
            "explorerUrl": .string("https://tonscan.org/transaction/abc"),
            "showsWhatIsGramMenu": .bool(true),
            "primaryButtonEnabled": .bool(true),
            "openWalletOnFinish": .bool(false),
        ]
        for (key, value) in overrides {
            record[key] = value
        }
        return .record(record)
    }

    private func makeRuntime(_ harness: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: harness.libraries, trust: .app).encoded())
        let environment = DefaultEnvironment(strings: [
            "Wallet.Staking.Reason": "Reason",
            "Wallet.Staking.DepositReason": "Staking Deposit",
            "Wallet.Staking.WithdrawalReason": "Staking Withdrawal",
            "Wallet.TransactionController.NetworkFee": "Network Fee",

            "Wallet.TransactionController.Transaction": "Transaction", "Wallet.TransactionController.Confirmation": "Confirmation",
            "Wallet.TransactionController.Ok": "OK", "Wallet.TransactionController.OpenMyMoney": "Open My Money",
            "Wallet.TransactionController.SendCollectible": "Send Collectible", "Wallet.TransactionController.SendAmount": "Send %@",
            "Wallet.TransactionRowItem.Purchased": "Purchased",
            "Wallet.TransactionController.Send": "Send", "TonAmountFormat.Gram": "%@ Gram", "TonAmountFormat.Grams": "%@ Grams",
            "Wallet.TransactionController.CommentPublicPrivacy": "The comment is visible to everyone.",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: harness.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompileOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testOpeningIntroStartsForExistingTransactionsOnly() throws {
        let transaction = Harness(baseRecord())
        let transactionRuntime = try makeRuntime(transaction)
        XCTAssertTrue(transactionRuntime.handle("willAppear"))
        XCTAssertEqual(transaction.calls, ["beginIntro"])

        let preview = Harness(baseRecord(["isPreview": .bool(true)]))
        let previewRuntime = try makeRuntime(preview)
        XCTAssertTrue(previewRuntime.handle("willAppear"))
        XCTAssertTrue(preview.calls.isEmpty)
    }

    func testAddressScrambleFollowsTheClockSlotWhileTheIntroRecordStaysStill() throws {
        let harness = Harness(baseRecord())
        var steps: [[Value]] = []
        harness.libraries.implement("walletDetails.scrambleIntro") { args in
            steps.append(args)
            let finished = (args.first?.asDouble ?? 0) >= 200
            return .record(["phase": .string(finished ? "" : "reveal"), "tick": .int(7), "reveal": .double(0.25)])
        }
        var scrambles: [[Value]] = []
        harness.libraries.implement("walletDetails.scramble") { args in
            scrambles.append(args)
            return .list([.record(["text": .string("xyz")])])
        }
        let runtime = try makeRuntime(harness)
        func address() -> String? {
            let row = elements(runtime, { $0.style.id == "detail_address" }).first
            var found: String?
            func visit(_ e: Element) { if e.kind == .text, e.style.spans != .null { found = LoomSpans.plainText(e.style.spans) }; e.children.forEach(visit) }
            row.map(visit)
            return found
        }
        XCTAssertEqual(address(), "UQAD DR")
        XCTAssertTrue(scrambles.isEmpty)
        runtime.set("intro", .record(["phase": .string("reveal"), "at": .double(5), "pace": .double(0.5)]))
        _ = runtime.flush()
        runtime.set("addressClock", .int(50))
        _ = runtime.flush()
        XCTAssertEqual(steps.last, [.int(50), .double(0.5)])
        XCTAssertEqual(address(), "xyz")
        XCTAssertEqual(scrambles.last, [.list([.record(["text": .string("UQAD DR"), "color": .string("text"), "mono": .bool(true)])]), .int(7), .double(0.25)])
        runtime.set("addressClock", .int(300))
        _ = runtime.flush()
        XCTAssertEqual(address(), "UQAD DR")
    }

    func testStakingDetailsShowReasonAndNetworkFeeWithoutCounterpartyActions() throws {
        let harness = Harness(baseRecord(["stakingAction": .int(0), "stakingAmount": .int(-20_000_000_000),
                                         "stakingFee": .int(25_000_000), "stakingFiatRate": .double(0.58), "stakingFiatCurrency": "$"]))
        let runtime = try makeRuntime(harness)
        let contents = elements(runtime, { $0.kind == .text }).map { $0.style.text }
        XCTAssertTrue(contents.contains("Staking Deposit"))
        XCTAssertTrue(contents.contains("Network Fee"))
        XCTAssertTrue(contents.contains("0.025"))
        XCTAssertTrue(contents.contains("~ $0.0145"))
        XCTAssertFalse(contents.contains("Alice"))
        XCTAssertTrue(elements(runtime, { $0.style.id == "detail_action_counterparty" }).isEmpty)
        guard case let .record(amount) = harness.heroCalls.last?.first else { return XCTFail("Missing amount fields") }
        XCTAssertEqual(amount["direction"]?.text, "outgoing")
        harness.push?(baseRecord(["stakingAction": .int(1), "stakingAmount": .int(5_000_000_000), "stakingFee": .int(0)]))
        let withdrawal = elements(runtime, { $0.kind == .text }).map { $0.style.text }
        XCTAssertTrue(withdrawal.contains("Staking Withdrawal"))
        XCTAssertFalse(withdrawal.contains("Network Fee"))
        guard case let .record(withdrawn) = harness.heroCalls.last?.first else { return XCTFail("Missing amount fields") }
        XCTAssertEqual(withdrawn["direction"]?.text, "incoming")
    }

    func testTransactionDetailsHeaderMenuAndPrimaryFinish() throws {
        let harness = Harness(baseRecord(["openWalletOnFinish": .bool(true)]))
        let runtime = try makeRuntime(harness)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(runtime.value(of: "headerTitle")?.text, "Transaction")
        XCTAssertEqual(elements(runtime, { $0.style.id == "amount" }).count, 1)
        XCTAssertEqual(elements(runtime, { $0.style.id == "details" }).count, 1)

        try tap(runtime, "detail_counterparty")
        try tap(runtime, "detail_action_counterparty")
        try tap(runtime, "detail_address")
        try tap(runtime, "detail_action_fee")
        try tap(runtime, "whats_gram")

        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(harness.lastMenuItems.count, 2)
        XCTAssertTrue(runtime.handle("headerMenu", [.string("explorer")]))
        XCTAssertTrue(runtime.handle("headerMenu", [.string("whats_gram")]))
        XCTAssertTrue(runtime.handle("primary"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))

        XCTAssertEqual(harness.calls, [
            "onAppear",
            "closeModals true",
            "openChat 42",
            "sendToCounterparty 42 UQADDR",
            "copyAddress UQADDR",
            "showFeeInfo",
            "showWhatsGram true",
            "menu headerMenu 2",
            "openUrl https://tonscan.org/transaction/abc",
            "showWhatsGram false",
            "done",
            "openWallet",
        ])
    }

    func testCommentSpoilerDecryptAndLongCommentExpansion() throws {
        let harness = Harness(baseRecord([
            "commentBubble": .record([
                "text": .string("Encrypted comment"),
                "incoming": .bool(true),
                "isSpoiler": .bool(true),
                "isDecrypting": .bool(false),
            ]),
        ]))
        let runtime = try makeRuntime(harness)
        try tap(runtime, "comment_bubble")
        XCTAssertEqual(harness.calls, ["decryptComment"])

        let longComment = baseRecord([
            "commentBubble": .record([
                "text": .string("Long revealed comment"),
                "incoming": .bool(true),
                "isSpoiler": .bool(false),
                "isDecrypting": .bool(false),
                "longLayout": .record([
                    "smooth": .bool(false),
                    "bubble": .string("walletTransaction:bubble:in:l-ffffffff-000000ff"),
                    "collapsed": .record([
                        "width": .int(260), "height": .int(62),
                        "bodySpans": .list([.record(["text": .string("Long revealed comment"), "host": .string("longComment.collapsed"), "gen": .int(1)])]),
                        "bodyX": .int(20), "bodyY": .int(7), "bodyWidth": .int(220), "bodyHeight": .int(48),
                        "toggleSpans": .list([.record(["text": .string("Show more"), "host": .string("longComment.toggle"), "gen": .int(2)])]),
                        "toggleX": .int(180), "toggleY": .int(38), "toggleWidth": .int(60), "toggleHeight": .int(16),
                    ]),
                    "expanded": .record([
                        "width": .int(270), "height": .int(126),
                        "bodySpans": .list([.record(["text": .string("Long revealed comment"), "host": .string("longComment.expanded"), "gen": .int(3)])]),
                        "bodyX": .int(20), "bodyY": .int(7), "bodyWidth": .int(230), "bodyHeight": .int(112),
                    ]),
                ]),
            ]),
        ])
        harness.push?(longComment)
        _ = runtime.flush()
        let collapsed = try XCTUnwrap(elements(runtime, { $0.style.id == "comment_bubble" }).first)
        XCTAssertEqual(collapsed.style.accessibilityRole, "button")
        XCTAssertEqual(collapsed.style.height, 62)
        let bubbleName = "walletTransaction:bubble:in:l-ffffffff-000000ff"
        let bubbles = elements(runtime, { $0.style.image == bubbleName })
        XCTAssertEqual(bubbles.map { $0.style.height }, [62, 126])
        XCTAssertEqual(bubbles.map { $0.style.opacity }, [1, 0])
        XCTAssertTrue(bubbles.allSatisfy { $0.style.accessibilityRole == "none" })
        XCTAssertEqual(collapsed.style.offsetX, -3)
        XCTAssertNotNil(collapsed.style.onTap)
        XCTAssertEqual(elements(runtime, { $0.kind == .text && $0.style.accessibilityRole == "none" && $0.style.offsetX == 20 }).count, 1)
        XCTAssertEqual(elements(runtime, { $0.kind == .text && $0.style.offsetX == 180 }).count, 1)
        try tap(runtime, "comment_bubble")
        let expanded = try XCTUnwrap(elements(runtime, { $0.style.id == "comment_bubble" }).first)
        XCTAssertEqual(expanded.style.accessibilityRole, "staticText")
        XCTAssertEqual(expanded.style.height, 126)
        let expandedBubbles = elements(runtime, { $0.style.image == bubbleName })
        XCTAssertEqual(expandedBubbles.map { $0.style.opacity }, [0, 1])
        XCTAssertEqual(expandedBubbles.map { $0.style.height }, [62, 126])
        XCTAssertEqual(elements(runtime, { $0.kind == .text && $0.style.offsetX == 180 }).count, 0)
        XCTAssertNil(expanded.style.onTap)
        XCTAssertFalse(expanded.style.disabled)
        XCTAssertEqual(runtime.value(of: "commentExpanded")?.isTruthy, true)
        let reopened = try makeRuntime(Harness(longComment))
        XCTAssertEqual(elements(reopened, { $0.style.id == "comment_bubble" }).first?.style.height, 62)
    }

    func testKeyChangeAndCollectibleGiftReceiptStates() throws {
        let keyHarness = Harness(baseRecord([
            "isKeyChange": .bool(true),
            "showsAmount": .bool(false),
            "amount": .null,
        ]))
        let keyRuntime = try makeRuntime(keyHarness)
        XCTAssertEqual(elements(keyRuntime, { $0.style.id == "key_update_header" }).count, 1)
        XCTAssertEqual(elements(keyRuntime, { $0.style.id == "amount" }).count, 0)

        let giftHarness = Harness(baseRecord([
            "usesGiftReceipt": .bool(true),
            "usesCollectibleModalHeader": .bool(true),
            "showsTopGap": .bool(false),
            "showsAmount": .bool(false),
            "amount": .null,
            "showsWhatsGramLink": .bool(false),
            "heroCollectible": .record([
                "name": .string("Plush Pepe #42"),
                "gift": .bool(true),
                "pill": .bool(true),
                "close": .bool(true),
                "operation": .record(["kind": "purchased"]),
                "collectionName": "",
                "description": .string(""),
                "subtitleTap": .bool(false),
                "collectionUrl": .string(""),
            ]),
        ]))
        let giftRuntime = try makeRuntime(giftHarness)
        XCTAssertEqual(elements(giftRuntime, { $0.style.text == "Purchased" }).count, 1)
        XCTAssertEqual(elements(giftRuntime, { $0.style.id == "collectible_hero" }).count, 1)
        XCTAssertEqual(elements(giftRuntime, { $0.style.image == "walletHero:backdrop:1:83" }).count, 1)
        XCTAssertEqual(elements(giftRuntime, { $0.style.id == "whats_gram" }).count, 0)
        XCTAssertEqual(elements(giftRuntime, { $0.style.id == "transaction_collectible_menu" }).count, 1)
        try tap(giftRuntime, "transaction_collectible_close")
        XCTAssertEqual(giftHarness.calls, ["done"])
    }

    private func moreHidden(_ runtime: LoomRuntime) -> Value? {
        guard case let .record(button)? = runtime.value(of: "moreButton") else { return nil }
        return button["hidden"]
    }

    func testAmountUsesTheSharedHero() throws {
        let fields = Value.record(["amount": .string("10000000000"), "direction": .string("incoming"), "currency": .string("ton"), "fiat": .string("$30"), "pending": .bool(false), "failed": .bool(false), "showsHero": .bool(true)])
        let harness = Harness(baseRecord(["contentWidth": .int(400), "amount": .record(["fields": fields])]))
        let runtime = try makeRuntime(harness)
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime, { $0.style.id == "amount" }).count, 1)
        XCTAssertEqual(elements(runtime, { $0.style.image == "walletAmount.diamond" }).count, 1)
        let call = try XCTUnwrap(harness.heroCalls.last)
        XCTAssertEqual(call[0], fields)
        XCTAssertEqual(call[1].asDouble, 400)
        XCTAssertEqual(call[2], .list([.string("Wallet.TransactionAmountRowItem.Gram"), .string("Wallet.TransactionAmountRowItem.Usdt"), .string("Wallet.TransactionAmountRowItem.Processing"), .string("Wallet.TransactionAmountRowItem.Failed")]))
    }

    func testButtonsMenuAndGuards() throws {
        let harness = Harness(baseRecord([
            "isPreview": .bool(true),
            "isTerminal": .bool(false),
            "showsCommentInput": .bool(true),
            "hasCollectible": .bool(false),
            "lockEnabled": .bool(false),
            "explorerUrl": .string(""),
            "showsWhatIsGramMenu": .bool(false),
            "previewAmount": .string("10"),
            "primaryButtonEnabled": .bool(false),
        ]))
        let runtime = try makeRuntime(harness)
        XCTAssertEqual(runtime.value(of: "primaryButton"), .record(["title": .string("Send 10 Grams"), "enabled": .bool(false)]))
        XCTAssertEqual(moreHidden(runtime), .bool(true))
        try tap(runtime, "encrypt_comment")
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertTrue(harness.calls.isEmpty)
        XCTAssertTrue(runtime.handle("submit", [.string("comment_input")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(harness.calls, ["send"])

        harness.calls.removeAll()
        harness.push?(baseRecord([
            "primaryButtonEnabled": .bool(true),
            "openWalletOnFinish": .bool(false),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "primaryButton"), .record(["title": .string("OK"), "enabled": .bool(true)]))
        XCTAssertEqual(moreHidden(runtime), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(harness.calls, ["done"])
    }

    func testPreviewCommentFilterEncryptAndSend() throws {
        let harness = Harness(baseRecord([
            "isPreview": .bool(true),
            "isTerminal": .bool(false),
            "showsCommentInput": .bool(true),
            "hasCollectible": .bool(false),
            "comment": .string("Dinner"),
            "encryptComment": .bool(false),
            "lockEnabled": .bool(true),
            "previewAmount": .string("10"),
            "primaryButtonEnabled": .bool(true),
        ]))
        let runtime = try makeRuntime(harness)
        XCTAssertEqual(runtime.value(of: "commentInput")?.text, "Dinner")
        let field = try XCTUnwrap(elements(runtime, { $0.style.id == "comment_input" }).first)
        XCTAssertEqual(field.style.rich, .record(["transforms": .bool(false)]))
        let openLock = try XCTUnwrap(elements(runtime, { $0.style.image == "walletCommentLock.open" }).first)
        XCTAssertFalse(openLock.style.disabled)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertTrue(runtime.handle("input", [.string("comment_input"), .string("123456789012345")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "commentInput")?.text, "123456789012")
        try tap(runtime, "encrypt_comment")
        XCTAssertTrue(runtime.handle("primary"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))

        XCTAssertEqual(harness.calls, [
            "focus comment_input",
            "updateComment 123456789012",
            "toggleEncryptComment",
            "send",
        ])

        harness.calls.removeAll()
        harness.push?(baseRecord([
            "isPreview": .bool(true),
            "showsCommentInput": .bool(true),
            "encryptComment": .bool(true),
            "lockEnabled": .bool(false),
        ]))
        let closedLock = try XCTUnwrap(elements(runtime, { $0.style.image == "walletCommentLock.closed" }).first)
        XCTAssertTrue(closedLock.style.disabled)
        XCTAssertEqual(runtime.value(of: "commentInput")?.text, "123456789012")
        XCTAssertTrue(runtime.handle("submit", [.string("comment_input")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(harness.calls, ["send"])

        harness.calls.removeAll()
        harness.push?(baseRecord([
            "isPreview": .bool(true),
            "isTerminal": .bool(true),
            "showsCommentInput": .bool(false),
            "primaryButtonEnabled": .bool(true),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(elements(runtime, { $0.style.id == "encrypt_comment" }).count, 0)
        XCTAssertTrue(runtime.handle("primary"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(harness.calls, ["done"])
    }

    func testCollectiblePreviewCommentAndExplorerOnlyMenu() throws {
        let harness = Harness(baseRecord([
            "isPreview": .bool(true),
            "isTerminal": .bool(false),
            "showsCommentInput": .bool(true),
            "hasCollectible": .bool(true),
            "explorerUrl": .string(""),
            "showsWhatIsGramMenu": .bool(false),
            "primaryButtonEnabled": .bool(true),
        ]))
        let runtime = try makeRuntime(harness)
        XCTAssertEqual(elements(runtime, { $0.style.id == "comment_input" }).count, 1)
        XCTAssertEqual(elements(runtime, { $0.style.id == "encrypt_comment" }).count, 0)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertTrue(runtime.handle("input", [.string("comment_input"), .string("Gift for you!!")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "commentInput")?.text, "Gift for you")
        XCTAssertTrue(runtime.handle("submit", [.string("comment_input")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(harness.calls, ["focus comment_input", "updateComment Gift for you", "send"])

        let menuHarness = Harness(baseRecord(["showsWhatIsGramMenu": .bool(false)]))
        let menuRuntime = try makeRuntime(menuHarness)
        XCTAssertTrue(menuRuntime.handle("rightButton"))
        XCTAssertEqual(menuHarness.lastMenuItems.count, 1)
        XCTAssertTrue(menuRuntime.handle("headerMenu", [.string("explorer")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(menuHarness.calls, ["menu headerMenu 1", "openUrl https://tonscan.org/transaction/abc"])
    }
}
