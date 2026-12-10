import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-076), legacy file packages/WalletUI/Sources/WalletUI/WalletSendController.swift at cfe1393125^:
// - Opening refreshes the balance and starts gasless info updates (1082-1084)
// - Initial state from peer, transfer link address/amount/comment and locked recipient public key (1090-1109, 1150-1153)
// - A non-peer address looks up its linked Telegram owner and remembers it (1228-1259)
// - Network fee is estimated 0.4 s after the fee request changes; loading, value and unavailable states (1261-1311, 265-289)
// - Wallet state drives balance, gasless info, loading, currency and rate; a lost rate falls back to Gram mode; a changed wallet abandons restoration (1313-1364)
// - A peer recipient's TON address is resolved through getUserAddresses; failure ends resolving or drops the resolved address (1366-1412)
// - Resolving an unknown peer shows the Resolving row; otherwise the recipient card (659-686)
// - The amount section only shows once a recipient is resolved or in peer mode (689-690)
// - Typing an amount updates it; a value below transferMinAmount is clamped with a shake (1150-1157, 1179-1192)
// - The rate pill toggles Gram/fiat only when a valid rate exists (1193-1205, 717-731)
// - Insufficient funds row with inline deposit link, balance row, deposit row when balance is empty (733-765)
// - Deposit (row link or menu) opens WalletReceiveController, only with a wallet (1173-1178, 1762-1768)
// - The comment bubble and the menu Add/Edit Comment open the comment editor, peer mode only (1162-1172, 1770-1773, 744-753)
// - Recipient info, copy address and open peer chat (closes all modals) actions (1144-1147, 1206-1214)
// - Primary button and Return submit; button title Continue / Send <amount> / Sending, enabled = walletCanSend (712, 1650-1736)
// - Submit: ignores while resolving signing access; clamps; requires walletCanSend and a resolved recipient (1608-1626)
// - Submit with signing key previews/sends; with exportable phrase restores signing access with retry; otherwise imports the phrase; while syncing shows a toast (1638-1655)
// - Peer mode sends directly: waits for the fee, beginWalletFlow, registerPendingTransfer, submitWalletPeerTransferDetached, then closes and calls completed; errors show an alert (1478-1570, 1414-1426)
// - Non-peer mode closes and opens the WalletTransactionController preview (1625-1636)
// - Back header (inside the recipient flow) leaves without confirmation; close header closes (1778-1784)
// - Dismiss: closes when empty, cancels an in-flight send and closes, otherwise asks to discard, a comment from a transfer link counting as input in either mode; cancel restores amount focus (1792-1844)
// - Comment editor: filter and 960-byte limit, public switch, trimmed result (empty = nil), Add/Edit title and Add/Save button (1846-1925)
// - Analytics walletTransfer and walletTransferComment (1676, 1904)

final class WalletSendFlowTests: XCTestCase {
    private final class Stubs {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var menuItems: [Value] = []
    }

    private func sendSource() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.send.loom")
    }

    private func compileScreen(libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        let file = try sendSource().standardizedFileURL.resolvingSymlinksInPath()
        return try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), prelude: LoomPrelude.telegram,
                                        libraries: libraries, trust: trust, modules: LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent()),
                                        sourceID: file.path)
    }

    private func commentSource() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.sendComment.loom"), encoding: .utf8)
    }

    private func recipientRecord(height: Int, revision: Int) -> Value {
        .record([
            "revision": .int(revision),
            "key": .string("l-ffffff-000000"),
            "height": .double(Double(height)),
            "hasPeer": .bool(true),
            "avatar": .string("peer:1"),
            "avatarY": .double(12),
            "nameSpans": .list([]),
            "nameX": .double(60),
            "nameY": .double(10),
            "nameW": .double(120),
            "nameH": .double(17),
            "hasUsername": .bool(true),
            "usernameSpans": .list([]),
            "usernameX": .double(186),
            "usernameY": .double(10),
            "usernameW": .double(60),
            "usernameH": .double(15),
            "addressSpans": .list([]),
            "addressX": .double(60),
            "addressY": .double(30),
            "addressW": .double(200),
            "addressH": .double(28),
            "canInfo": .bool(true),
            "canOpenPeer": .bool(true),
            "label": .string("Name"),
            "value": .string("@name"),
        ])
    }

    private func ratePillRecord(shown: Bool) -> Value {
        .record([
            "shown": .bool(shown),
            "animates": .bool(false),
            "revision": .int(0),
            "text": .string("~12.50 USD"),
            "titleWidth": .double(60),
            "titleHeight": .double(16),
            "gram": .bool(false),
            "a11y": .string("~12.50 USD"),
            "key": .string("l-ffffff-000000-8e8e93"),
            "spinSince": .double(1),
        ])
    }

    private func descendants(_ runtime: LoomRuntime, of root: Element, where match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func sendState(
        isPeerMode: Bool = true,
        hasSelectedPeer: Bool = true,
        hasRecipient: Bool = true,
        isResolving: Bool = false,
        recipientHeight: Int? = 60,
        recipientRevision: Int = 0,
        ratePillShown: Bool = true,
        presentationRevision: Int = 0,
        buttonRevision: Int = 0,
        amount: Int = 5_000_000_000,
        amountText: String = "5",
        amountRevision: Int = 0,
        balance: Int = 100_000_000_000,
        isLoading: Bool = false,
        comment: String = "",
        hasWallet: Bool = true,
        isSending: Bool = false,
        fiatAmount: String? = nil
    ) -> Value {
        .record([
            "ready": .bool(true),
            "themeKey": .string("l-ffffff-000000"),
            "isPeerMode": .bool(isPeerMode),
            "hasSelectedPeer": .bool(isPeerMode && hasSelectedPeer),
            "hasRecipient": .bool(hasRecipient),
            "isResolving": .bool(isResolving),
            "recipientHeight": recipientHeight.map(Value.int) ?? .null,
            "recipient": recipientHeight.map { recipientRecord(height: $0, revision: recipientRevision) } ?? .null,
            "ratePill": ratePillRecord(shown: ratePillShown),
            "presentationRevision": .int(presentationRevision),
            "buttonRevision": .int(buttonRevision),
            "amount": .int(amount),
            "amountText": .string(amountText),
            "amountRevision": .int(amountRevision),
            "gramAmount": .string(amountText),
            "balance": .int(balance),
            "balanceAmount": .string(String(balance / 1_000_000_000)),
            "isLoading": .bool(isLoading),
            "comment": .string(comment),
            "hasWallet": .bool(hasWallet),
            "isResolvingSigningAccess": false,
            "isSending": .bool(isSending),
            "isSelfTransfer": false,
            "gaslessEligible": false,
            "hasFeeRequest": .bool(hasWallet && hasRecipient),
            "feeEstimate": .record(["matchesRequest": true, "amount": "0.0054"]),
            "fiatAmount": fiatAmount.map(Value.string) ?? .null,
            "currency": "USD",
        ])
    }

    private func makeSendRuntime(_ stubs: Stubs, initial: Value? = nil) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let first = initial ?? sendState()
        libraries.implementSource("walletSend.state") { _, _, update in
            update(first)
            stubs.update = update
            return {}
        }
        libraries.implement("walletStaking.formatAmount") { args in .string(args.first?.text ?? "") }
        for name in ["setAll", "submit", "help"] {
            libraries.implementAction("walletStaking." + name) { args, _ in
                stubs.calls.append(([name] + args.map(\.text)).joined(separator: " "))
            }
        }
        libraries.implementAction("wallet.alert") { args, _ in
            stubs.calls.append((["alert"] + args.map(\.text)).joined(separator: " "))
        }
        libraries.implement("walletSend.filterComment") { args in
            .string(String(args[0].text.prefix(10)))
        }
        for name in ["updateAmount", "toggleMode", "submit", "deposit", "editComment", "showRecipientInfo", "copyAddress", "openPeer", "cancelSend", "confirmDiscard", "close", "focusAmount", "shakeAmount", "presentForm", "dismissForm"] {
            libraries.implementAction("walletSend." + name) { args, _ in
                stubs.calls.append(([name] + args.map { $0 == .null ? "nil" : $0.text }).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.done") { args, _ in
            stubs.calls.append("done" + (args.isEmpty ? "" : " " + args[0].text))
        }
        libraries.implementAction("ui.menu") { args, _ in
            stubs.calls.append("menu " + args[0].text)
            if case let .list(items) = args[1] {
                stubs.menuItems = items
            }
        }
        let document = try Document(data: compileScreen(libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertNil(document.meta["button"])
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["rightButton"], .string("more"))
        XCTAssertEqual(document.meta["analytics"], .string("wallet.transfer"))
        let strings = DefaultEnvironment(strings: [
            "Wallet.SendController.Continue": "Continue",
            "Wallet.SendController.Sending": "Sending…",
            "Wallet.SendController.SendPrefix": "Send ",
            "Wallet.SendController.Grams": "Grams",
            "Wallet.SendController.Balance": "Balance: %@",
            "TonAmountFormat.Gram": "%@ Gram",
            "TonAmountFormat.Grams": "%@ Grams",
        ])
        let runtime = LoomRuntime(document: document, environment: strings, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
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

    private func stakingPool(halted: Bool = false, depositsClosed: Bool = false) -> Value {
        .record([
            "balance": .int(20_000_000_000), "depositReserve": .int(1_000_000_000), "separator": ".",
            "info": .record(["staked": .int(12_000_000_000), "available": .int(3_000_000_000),
                             "apr": .double(0.042), "halted": .bool(halted), "depositsClosed": .bool(depositsClosed), "closesAt": .int(1800000000)])
        ])
    }

    func testStakeAllReservesGasAndAnEditedAmountClearsAll() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        runtime.set("stakingMode", "stake")
        runtime.set("staking", stakingPool())
        try tap(runtime, "stakingAll")
        XCTAssertEqual(stubs.calls.last, "setAll 18940000000")
        XCTAssertEqual(runtime.value(of: "stakingAll"), .bool(true))
        XCTAssertTrue(runtime.handle("input", ["amount", "5"]))
        XCTAssertEqual(runtime.value(of: "stakingAll"), .bool(false))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls.last, "submit false 5000000000 false stakingResult")
        XCTAssertEqual(runtime.value(of: "stakingBusy"), .bool(true))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls.filter { $0.hasPrefix("submit") }.count, 1)
        XCTAssertTrue(runtime.handle("stakingResult", ["insufficient", .int(6_000_000_000)]))
        XCTAssertEqual(runtime.value(of: "stakingBusy"), .bool(false))
        XCTAssertTrue(stubs.calls.last?.hasPrefix("alert") == true)
    }

    func testStakingRespectsClosedDepositsAndUnstakingRespectsAHaltedPool() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        runtime.set("stakingMode", "stake")
        runtime.set("staking", stakingPool(depositsClosed: true))
        let submit = try XCTUnwrap(element(runtime, "stakingSubmit"))
        XCTAssertTrue(submit.style.disabled)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(stubs.calls.isEmpty)

        runtime.set("stakingMode", "unstake")
        XCTAssertFalse(try XCTUnwrap(element(runtime, "stakingSubmit")).style.disabled)
        try tap(runtime, "stakingAll")
        XCTAssertEqual(stubs.calls.last, "setAll 12000000000")
        runtime.set("staking", stakingPool(halted: true))
        XCTAssertTrue(try XCTUnwrap(element(runtime, "stakingSubmit")).style.disabled)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertFalse(stubs.calls.contains { $0.hasPrefix("submit") })
    }

    func testStakingAndSendShareFooterInsetsAndAmountControl() throws {
        let send = try makeSendRuntime(Stubs())
        let size = CGSize(width: 360, height: 420)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        func buttonFrame(_ id: String, in runtime: LoomRuntime) throws -> CGRect {
            let button = try XCTUnwrap(element(runtime, id))
            layout.layout(runtime.root, in: size)
            var frame = button.frame
            var parent = button.parent
            while let ancestor = parent {
                frame.origin.x += ancestor.frame.minX
                frame.origin.y += ancestor.frame.minY
                parent = ancestor.parent
            }
            return frame
        }

        let sendFrame = try buttonFrame("sendButton", in: send)
        XCTAssertEqual(sendFrame, CGRect(x: 20, y: 360, width: 320, height: 40))
        let sendAmount = try XCTUnwrap(element(send, "amount"))
        for (mode, title) in [("stake", "StakeGrams"), ("unstake", "UnstakeGrams")] {
            let stubs = Stubs()
            let form = try makeSendRuntime(stubs)
            form.set("stakingMode", .string(mode))
            form.set("staking", stakingPool())
            XCTAssertTrue(form.handle("appear"))
            XCTAssertTrue(form.handle("willAppear"))
            XCTAssertEqual(stubs.calls, ["presentForm"])
            XCTAssertEqual(form.document.meta["closeButton"], .bool(true))
            XCTAssertEqual(form.value(of: "headerTitle"), .string("Wallet.Staking." + title))
            guard case let .record(more)? = form.value(of: "more") else {
                XCTFail("Missing staking header controls")
                continue
            }
            XCTAssertEqual(more["hidden"], .bool(true))
            XCTAssertEqual(element(form, "amount")?.style.image, sendAmount.style.image)
            XCTAssertEqual(try buttonFrame("stakingSubmit", in: form), sendFrame)
            try tap(form, "stakingAll")
            XCTAssertEqual(try buttonFrame("stakingSubmit", in: form), sendFrame)
        }
    }

    func testRecipientAndRatePillAndSubmitActions() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Send 5 Grams"), "enabled": .bool(true)]))
        XCTAssertEqual(runtime.value(of: "drawsFooter"), .bool(true))
        let sendButton = try XCTUnwrap(element(runtime, "sendButton"))
        XCTAssertFalse(sendButton.style.disabled)
        XCTAssertEqual(sendButton.style.accessibilityLabel, "Send 5 Grams")
        XCTAssertEqual(runtime.value(of: "amountText"), .string("5"))
        XCTAssertNotNil(element(runtime, "linked_recipient"))
        XCTAssertNotNil(element(runtime, "balance"))
        XCTAssertNotNil(element(runtime, "fees"))

        for id in ["recipient_avatar", "recipient_address", "recipient_info", "rate_pill"] {
            try tap(runtime, id)
        }
        try tap(runtime, "sendButton")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("submit", [.string("amount")]))
        XCTAssertEqual(stubs.calls, ["openPeer", "copyAddress", "showRecipientInfo", "toggleMode", "submit", "submit", "submit"])
    }

    func testWalletControlsKeepBetaSlotsAndOpeningLifecycle() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .null)
        let amountSlot = try XCTUnwrap(element(runtime, "amount"))
        XCTAssertEqual(amountSlot.kind, .media)
        XCTAssertEqual(amountSlot.style.image, "walletSend:amount")
        XCTAssertEqual(amountSlot.style.height, 52)

        let recipient = try XCTUnwrap(element(runtime, "linked_recipient"))
        XCTAssertEqual(recipient.kind, .zstack)
        XCTAssertEqual(recipient.style.height, 60)
        let intro = try XCTUnwrap(descendants(runtime, of: recipient, where: { $0.kind == .media }).first)
        XCTAssertEqual(intro.style.image, "walletSend:recipientIntro")
        XCTAssertEqual(intro.style.height, 60)
        for id in ["recipient_avatar", "recipient_address", "recipient_info"] {
            XCTAssertFalse(descendants(runtime, of: recipient, where: { $0.style.id == id }).isEmpty, id)
        }

        let rate = try XCTUnwrap(element(runtime, "rate"))
        XCTAssertEqual(rate.kind, .zstack)
        XCTAssertEqual(rate.style.height, 26)
        XCTAssertFalse(descendants(runtime, of: rate, where: { $0.style.id == "rate_pill" }).isEmpty)
        let title = try XCTUnwrap(descendants(runtime, of: rate, where: { $0.kind == .media }).first)
        XCTAssertEqual(title.style.image, "walletSend:rateTitle")
        let amount = try XCTUnwrap(element(runtime, "amount"))
        runtime.perform(action: try XCTUnwrap(amount.style.onChange), on: amount, arguments: [.string("0.12")])
        runtime.perform(action: try XCTUnwrap(amount.style.onTap), on: amount)
        XCTAssertTrue(runtime.handle("willAppear"))
        XCTAssertTrue(runtime.handle("willDisappear"))
        _ = runtime.handle("done")
        XCTAssertEqual(stubs.calls, ["updateAmount 0.12", "submit", "presentForm", "dismissForm"])
    }

    func testNativePresentationRefreshesWithoutChangingRecipientHeight() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        func intro(_ recipient: Element) throws -> Element {
            try XCTUnwrap(descendants(runtime, of: recipient, where: { $0.kind == .media }).first)
        }
        stubs.update?(sendState(amount: 0, amountText: ""))
        let recipient = try XCTUnwrap(element(runtime, "linked_recipient"))
        XCTAssertEqual(try intro(recipient).style.value, 0)
        XCTAssertEqual(recipient.style.height, 60)

        stubs.update?(sendState(recipientRevision: 1, presentationRevision: 1, amount: 0, amountText: ""))
        XCTAssertTrue(element(runtime, "linked_recipient") === recipient)
        XCTAssertEqual(try intro(recipient).style.value, 1)
        XCTAssertEqual(recipient.style.height, 60)
    }

    func testAmountInputClampingAndRevisionSync() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        XCTAssertTrue(runtime.handle("input", [.string("amount"), .string("12.5")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("12.5"))
        XCTAssertEqual(stubs.calls, ["updateAmount 12.5"])

        XCTAssertTrue(runtime.handle("clamped", [.string("0.01")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("0.01"))
        XCTAssertEqual(stubs.calls.last, "shakeAmount")

        stubs.update?(sendState(amountText: "16.25", amountRevision: 2))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "amountText"), .string("16.25"))
    }

    func testInsufficientFundsCommentAndEmptyBalanceStates() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs, initial: sendState(balance: 1_000_000_000, comment: "Dinner"))
        XCTAssertNotNil(element(runtime, "insufficient"))
        XCTAssertNotNil(element(runtime, "comment_bubble"))
        try tap(runtime, "insufficientDeposit")
        try tap(runtime, "comment_bubble")
        XCTAssertEqual(stubs.calls, ["deposit insufficientDeposit", "editComment"])

        stubs.update?(sendState(balance: 1_000_000_000, isLoading: true, comment: "Dinner"))
        XCTAssertNil(element(runtime, "insufficient"))
        XCTAssertNotNil(element(runtime, "balance"))

        stubs.update?(sendState(amount: 0, amountText: "", balance: 0))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "balance"))
        XCTAssertNotNil(element(runtime, "deposit"))
        try tap(runtime, "depositButton")
        XCTAssertEqual(stubs.calls.last, "deposit depositButton")
    }

    func testHeaderMenuAndDismissPaths() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs, initial: sendState(amount: 0, amountText: ""))
        XCTAssertTrue(runtime.handle("rightButton"))
        XCTAssertEqual(stubs.calls.last, "menu moreAction")
        XCTAssertEqual(stubs.menuItems.count, 2)
        XCTAssertTrue(runtime.handle("moreAction", [.string("deposit")]))
        XCTAssertTrue(runtime.handle("moreAction", [.string("comment")]))
        XCTAssertEqual(Array(stubs.calls.suffix(2)), ["deposit", "editComment"])

        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(stubs.calls.last, "close")

        XCTAssertTrue(runtime.handle("input", [.string("amount"), .string("1")]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(stubs.calls.last, "confirmDiscard discardConfirmed discardCancelled")
        XCTAssertTrue(runtime.handle("discardCancelled"))
        XCTAssertEqual(stubs.calls.last, "focusAmount")
        XCTAssertTrue(runtime.handle("discardConfirmed"))
        XCTAssertEqual(stubs.calls.last, "close")

        stubs.update?(sendState(isSending: true))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(Array(stubs.calls.suffix(2)), ["cancelSend", "close"])

        XCTAssertTrue(runtime.handle("back"))
        XCTAssertEqual(stubs.calls.last, "done back")
    }

    func testCommentEditorScreen() throws {
        let libraries = LoomTelegramLibraries.registry()
        var doneResult: Value?
        libraries.implement("walletSend.filterComment") { args in
            .string(String(args[0].text.prefix(12)))
        }
        libraries.implementAction("ui.done") { args, _ in
            doneResult = args.first
        }
        let document = try Document(data: LoomCompiler.compile(try commentSource(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["width"], .int(320))
        XCTAssertEqual(document.meta["analytics"], .string("wallet.transfer.comment"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertTrue(runtime.handle("input", [.string("comment"), .string("  hello world extra  ")]))
        try tap(runtime, "public")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(doneResult, .record(["comment": .string("hello worl"), "isPublic": .bool(true)]))
    }
    private func menuTitles(_ stubs: Stubs) -> [String] {
        stubs.menuItems.compactMap { item in
            if case let .record(fields) = item { return fields["title"]?.text }
            return nil
        }
    }

    func testMenuVariantsFollowWalletAndPeerMode() throws {
        let depositOnly = Stubs()
        let runtime1 = try makeSendRuntime(depositOnly, initial: sendState(isPeerMode: false, hasWallet: true))
        XCTAssertTrue(runtime1.handle("rightButton"))
        XCTAssertEqual(menuTitles(depositOnly), ["Wallet.SendController.DepositFunds"])

        let commentOnly = Stubs()
        let runtime2 = try makeSendRuntime(commentOnly, initial: sendState(isPeerMode: true, comment: "Dinner", hasWallet: false))
        XCTAssertTrue(runtime2.handle("rightButton"))
        XCTAssertEqual(menuTitles(commentOnly), ["Wallet.SendController.EditComment"])

        let both = Stubs()
        let runtime3 = try makeSendRuntime(both, initial: sendState(isPeerMode: true, comment: "", hasWallet: true))
        XCTAssertTrue(runtime3.handle("rightButton"))
        XCTAssertEqual(menuTitles(both), ["Wallet.SendController.DepositFunds", "Wallet.SendController.AddComment"])

        let none = Stubs()
        let runtime4 = try makeSendRuntime(none, initial: sendState(isPeerMode: false, hasWallet: false))
        XCTAssertTrue(runtime4.handle("rightButton"))
        XCTAssertTrue(none.calls.isEmpty)
    }

    func testPrimaryButtonIsDrawnWithNativeTitleAndFollowsButtonRevision() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        let button = try XCTUnwrap(element(runtime, "sendButton"))
        XCTAssertEqual(button.style.height, 40)
        let title = try XCTUnwrap(descendants(runtime, of: button, where: { $0.kind == .media }).first)
        XCTAssertEqual(title.style.image, "walletSend:buttonTitle")
        XCTAssertEqual(title.style.height, 40)
        XCTAssertEqual(title.style.value, 0)

        stubs.update?(sendState(buttonRevision: 3, balance: 0, fiatAmount: "25"))
        _ = runtime.flush()
        let updated = try XCTUnwrap(element(runtime, "sendButton"))
        XCTAssertTrue(updated.style.disabled)
        XCTAssertEqual(updated.style.accessibilityLabel, "Send 5 Grams, ~25 USD")
        let retitled = try XCTUnwrap(descendants(runtime, of: updated, where: { $0.kind == .media }).first)
        XCTAssertEqual(retitled.style.value, 3)
    }

    func testSendButtonIsReachableForAccessibility() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        var node: Element? = try XCTUnwrap(element(runtime, "sendButton"))
        XCTAssertEqual(node?.style.accessibilityRole, "button")
        node = node?.parent
        while let ancestor = node {
            XCTAssertNotEqual(ancestor.style.accessibilityRole, "none", ancestor.style.id)
            node = ancestor.parent
        }
    }

    func testPageModeHidesTheDrawnFooterAndKeepsTheParentButton() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs)
        runtime.set("drawsFooter", .bool(false))
        XCTAssertNil(element(runtime, "sendButton"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Send 5 Grams"), "enabled": .bool(true)]))
    }

    func testResolvingRowAmountSectionAndButtonState() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs, initial: sendState(hasSelectedPeer: false, hasRecipient: false, isResolving: true, recipientHeight: nil, amount: 0, amountText: ""))
        XCTAssertNotNil(element(runtime, "recipient"))
        XCTAssertNil(element(runtime, "linked_recipient"))
        XCTAssertNotNil(element(runtime, "rate"))
        XCTAssertNotNil(element(runtime, "fees"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Send Grams"), "enabled": .bool(false)]))
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sendButton")).style.disabled, true)

        stubs.update?(sendState(isPeerMode: false, hasRecipient: false, recipientHeight: nil))
        XCTAssertNil(element(runtime, "rate"))
        XCTAssertNil(element(runtime, "fees"))
        XCTAssertTrue(try XCTUnwrap(element(runtime, "sendButton")).style.disabled)

        stubs.update?(sendState(isPeerMode: false))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "recipient"))
        XCTAssertNotNil(element(runtime, "linked_recipient"))
        XCTAssertNotNil(element(runtime, "rate"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Continue"), "enabled": .bool(true)]))
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sendButton")).style.disabled, false)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sendButton")).style.accessibilityLabel, "Continue")

        stubs.update?(sendState(isSending: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Sending…"), "enabled": .bool(false)]))
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sendButton")).style.disabled, true)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "sendButton")).style.accessibilityLabel, "Sending…")
    }

    func testCommentOnlyInputAsksToDiscard() throws {
        let stubs = Stubs()
        let runtime = try makeSendRuntime(stubs, initial: sendState(amount: 0, amountText: "", comment: "Dinner"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(stubs.calls.last, "confirmDiscard discardConfirmed discardCancelled")

        let addressMode = Stubs()
        let runtime2 = try makeSendRuntime(addressMode, initial: sendState(isPeerMode: false, amount: 0, amountText: "", comment: "Transfer link"))
        XCTAssertTrue(runtime2.handle("close"))
        XCTAssertEqual(addressMode.calls.last, "confirmDiscard discardConfirmed discardCancelled")

        let empty = Stubs()
        let runtime3 = try makeSendRuntime(empty, initial: sendState(isPeerMode: false, amount: 0, amountText: ""))
        XCTAssertTrue(runtime3.handle("close"))
        XCTAssertFalse(empty.calls.contains { $0.hasPrefix("confirmDiscard") })
    }

    func testCommentEditorInitialStateAndEmptyResult() throws {
        let libraries = LoomTelegramLibraries.registry()
        var doneResult: Value?
        libraries.implement("walletSend.filterComment") { args in .string(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in doneResult = args.first }
        var passedKeys = 0
        libraries.implementAction("ui.pass") { _, _ in passedKeys += 1 }
        let document = try Document(data: LoomCompiler.compile(try commentSource(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, initialState: ["comment": .string("Lunch"), "isPublic": .bool(true)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "comment"), .string("Lunch"))
        XCTAssertEqual(runtime.value(of: "isPublic"), .bool(true))
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertEqual(passedKeys, 1)
        XCTAssertNil(doneResult)
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertEqual(doneResult, .record(["comment": .string("Lunch"), "isPublic": .bool(true)]))

        XCTAssertTrue(runtime.handle("input", [.string("comment"), .string("   ")]))
        try tap(runtime, "public")
        XCTAssertTrue(runtime.handle("submit", [.string("comment")]))
        XCTAssertEqual(doneResult, .record(["comment": .string(""), "isPublic": .bool(false)]))
    }
}
