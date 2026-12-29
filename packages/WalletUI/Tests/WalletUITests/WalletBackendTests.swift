import AccountTestSupport
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
@testable import WalletContext
import WalletRules
@testable import WalletUI
import XCTest

final class WalletBackendTests: WalletUITestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var backend: LoomAppDataAccountBackend!
    private var wallet: WalletContext!
    private var context: WalletTestContext!
    private var features: WalletFeatures!
    private var stops: [() -> Void] = [], held: [AnyObject] = []
    private var questions: [(title: String, answer: (Bool) -> Void)] = []
    private var shown: LoomRecord = [:]
    private var stakingAnswers: [[Value]] = []

    override func setUpWithError() throws {
        WalletTestTheme.install()
        context = WalletTestContext(try OfflineAccount.open(at: root.path).account)
        let engine = context.engine
        LoomAsk.presentProvider = { [unowned self] _, spec, _, _, _, _, _, reply in
            guard case let .record(fields) = spec else { return XCTFail("no question") }
            questions.append((fields["title"]?.text ?? "", { reply(LoomAsk.answer(button: $0 ? "ok" : "cancel", checked: false)) }))
        }
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        features = WalletFeatures(context: context)
        let hooks = LoomAppDataAccountHooks(visibility: .single(visibility))
        backend = LoomAppDataAccountBackend(engine: engine, hooks: hooks)
        wallet = WalletContext(engine: engine, storageNamespace: "tests", applicationInForeground: .single(true), accountIsCurrent: .single(true), networkAvailable: .single(false), log: { _ in })
        let impl = wallet.impl
        Task { await impl.receiveServerWalletState(.empty(creating: false), revision: 1) }
        try wait { if case .restoring = self.wallet.stateValue.phase { false } else { true } }
    }

    override func tearDown() {
        stops.forEach { $0() }
        LoomAsk.presentProvider = nil
        LoomModals.closeAll(in: context.window)
        (held, questions) = ([], [])
        (stops, features, wallet, backend, context, shown) = ([], nil, nil, nil, nil, [:])
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }

    private func show(_ update: LoomAppDataUpdate) {
        if case let .record(fields) = update.value { shown = fields }
    }

    private var call = LoomCall { _, _ in }

    private func arguments(_ state: [String: Value] = [:], _ native: [String: Any] = [:]) -> LoomScreenArguments {
        LoomScreenArguments(environment: context.loomUI, account: context, state: state, native: native.merging(["wallet": wallet!]) { $1 })
    }

    private func search(_ query: String, _ native: [String: Any] = [:]) throws -> LoomScreenModal {
        let modal = try XCTUnwrap(LoomScreens.modal("wallet.recipient", context: context, state: ["initialAddress": .string(query)], native: native.merging(["wallet": wallet!]) { $1 }))
        held.append(modal)
        _ = modal.view
        call = LoomCall(origin: try XCTUnwrap(modal.screen.loomView), send: { _, _ in })
        stops.append(try XCTUnwrap(features.observe(try XCTUnwrap(LoomReadRequest(.walletRecipients, [])), call, backend) { [unowned self] in show($0) }))
        return modal
    }

    private func perform(_ operation: LoomAppDataAction, _ arguments: [Value]) throws {
        XCTAssertTrue(features.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), call, backend))
    }

    private func failure<Answer>(of signal: Signal<Answer, WalletContext.WalletError>) throws -> WalletContext.WalletError {
        var error: WalletContext.WalletError?, answers = 0
        let disposable = (signal |> deliverOnMainQueue).start(next: { _ in answers += 1 }, error: { error = $0 })
        defer { disposable.dispose() }
        try wait { error != nil }
        XCTAssertEqual(answers, 0)
        return try XCTUnwrap(error)
    }

    func testAnOrderIsPreparedOnlyForTheBalanceAndTheWalletItWasMadeFor() throws {
        func answer(_ amount: Int64, all: Bool = false, balance: Int64?, identity: WalletContext.WalletInfo? = nil) throws -> WalletContext.WalletError {
            wallet.output.publish(state: WalletSamples.state(balance: balance))
            let order = LoomTransferOrder(address: WalletSamples.otherRaw, amount: amount, sendAll: all, comment: nil, encrypted: false, estimatedFee: nil)
            return try failure(of: LoomAppDataAccountBackend.prepareOrder(order, wallet: wallet, session: nil, identity: identity))
        }
        XCTAssertEqual(try answer(21, balance: 20), .insufficientBalance(required: 21))
        XCTAssertEqual(try answer(1, balance: nil), .insufficientBalance(required: 1))
        XCTAssertEqual(try answer(19, all: true, balance: 20), .previewFailed)
        XCTAssertEqual(try answer(10, balance: 20, identity: WalletContext.WalletInfo(address: WalletSamples.own, publicKey: "another")), .authorizationCancelled)
        XCTAssertEqual(try answer(10, balance: 20, identity: WalletContext.WalletInfo(address: WalletSamples.otherRaw, publicKey: "made up")), .authorizationCancelled)
    }

    func testTheAmountScreenShowsBalanceLimitsAndRate() throws {
        let quota = WalletGaslessInfo(available: true, left: 3, resetAt: 0, minAmount: 100, relayerAddress: "")
        wallet.output.publish(state: WalletSamples.state(balance: 50, rate: WalletContext.FiatRate(unitsPerUsd: 1, unitsPerGram: 2.5)))
        let draft = try XCTUnwrap(WalletSendSession(arguments(["initialAddress": .string(WalletSamples.ownRaw), "initialAmount": .int(30), "stakingMode": "stake"])))
        stops.append(backend.observeTransfer(draft) { [unowned self] in show($0) })
        try wait { self.shown["ready"] == true && self.shown["balance"] == .int(50) }
        draft.updateState {
            ($0.revision, $0.gaslessInfo) = (2, quota)
            $0.feeEstimate = walletSendFeeRequest($0).map { WalletSendFeeEstimate(request: $0, fee: 4) }
        }
        try wait { self.shown["amountRevision"] == .int(2) }
        XCTAssertEqual(shown["amount"], .int(30))
        XCTAssertEqual(shown["minimumAmount"], .int(100_000_000))
        XCTAssertEqual(shown["gaslessMinimum"], .int(100_000_000))
        XCTAssertEqual(shown["currency"], "EUR")
        XCTAssertEqual(shown["rate"], .double(2.5))
        XCTAssertEqual(shown["scale"], .double(Double(Platform.current.screens.main?.backingScaleFactor ?? 2)))
        XCTAssertEqual(shown["isSelfTransfer"], true)
        XCTAssertEqual(shown["feeEstimate"], ["matchesRequest": true, "fee": .int(4)])
        XCTAssertEqual(shown["quota"], ["available": true, "left": .int(3), "minimum": .int(100)])

        wallet.output.publish(state: WalletSamples.state(address: nil, rate: WalletContext.FiatRate(unitsPerUsd: 1, unitsPerGram: 0)))
        try wait { self.shown["hasWallet"] == false }
        XCTAssertEqual(shown["balance"], .null)
        XCTAssertEqual(shown["rate"], .null)
        XCTAssertEqual(shown["isSelfTransfer"], false)
    }

    func testNothingIsSentWithoutASecretStore() throws {
        wallet.output.publish(state: WalletSamples.state(canSign: true, balance: 50))
        let info = WalletContext.WalletInfo(address: WalletSamples.own, publicKey: "made up", canSign: true)
        let order = LoomTransferOrder(address: WalletSamples.otherRaw, amount: 10, sendAll: false, comment: nil, encrypted: false, estimatedFee: nil)
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        XCTAssertEqual(try failure(of: wallet.beginWalletFlow(reason: "")), .unavailable)
        XCTAssertEqual(try failure(of: LoomAppDataAccountBackend.registerOrder(order, wallet: wallet, identity: info, peer: peer, key: nil)), .unavailable)
        XCTAssertTrue(wallet.stateValue.pendingTransfers.isEmpty)
    }

    private func stake() throws -> WalletSigning {
        wallet.output.publish(state: WalletSamples.state())
        try wait { self.wallet.stateValue.walletAddress != nil }
        let answers = LoomCall { [unowned self] _, values in stakingAnswers.append(values) }
        let signing = WalletSigning(context: context, wallet: wallet, window: { [context] in context!.window }, registered: { _ in XCTFail("nothing was sent") })
        backend.submitStake(wallet, signing, answers, withdraw: false, amount: 5, all: false)
        XCTAssertTrue(signing.busy)
        try wait { !self.questions.isEmpty }
        return signing
    }

    func testAStakeEndsWithItsPage() throws {
        weak var signing = try stake()
        XCTAssertNil(signing)
        questions[0].answer(false)
        XCTAssertEqual(stakingAnswers, [])
    }

    func testAStakeThatIsNotConfirmedIsCancelled() throws {
        let signing = try stake()
        questions[0].answer(false)
        try wait { !self.stakingAnswers.isEmpty }
        XCTAssertFalse(signing.busy)
        XCTAssertEqual(stakingAnswers, [["cancelled", .null]])
    }

    func testHistoryRow() {
        func row(_ transaction: WalletContext.Transaction) -> LoomRecord {
            guard case let .record(fields) = LoomAppDataAccountBackend.walletHistoryItem(transaction, address: WalletSamples.own) else { return [:] }
            return fields
        }
        let own = row(.sample("2:made up", presentationId: "pending:2", amount: 20, fee: 3, peer: .address(WalletSamples.ownForContracts, domain: nil), currency: .usdt, status: .pending))
        XCTAssertEqual(own["tx"], "pending:2")
        XCTAssertEqual(own["rawAmount"], .int(20))
        XCTAssertEqual(own["fee"], .int(3))
        XCTAssertEqual(own["usdt"], true)
        XCTAssertEqual(own["status"], "pending")
        XCTAssertEqual(own["selfTransfer"], true)
        XCTAssertEqual(own["peer"], ["kind": "address", "address": .string(WalletSamples.ownForContracts), "domain": .null])
        XCTAssertEqual(row(.sample(peer: .address("no address", domain: nil)))["peer"], ["kind": "address", "address": "no address", "domain": .null])
        XCTAssertEqual(row(.sample(direction: .incoming, amount: 9_999_999))["history"], false)
        XCTAssertEqual(row(.sample(direction: .incoming, amount: 10_000_000))["history"], true)
        XCTAssertEqual(row(.sample(kind: .keyChange))["kind"], "keyChange")
        let moved = row(.sample(gift: .offerAccept(WalletOnchainGiftAction.Offer(offerAddress: "offer", counterpartyAddress: nil), isBuyer: true, price: 5, serviceFee: 1)))
        XCTAssertEqual(moved["hasOffer"], true)
        XCTAssertEqual(moved["giftMovedIn"], true)
    }

    func testRequestToConnect() throws {
        let connection = WalletContext.TonConnectRequest(id: "1", applicationName: "App", domain: "app.example", icon: nil, permissions: [.address, .proof("app.example")], requestsProof: true)
        stops.append(backend.walletRequest(approval(.connection(connection), bot: TelegramUser.sample(5, "Shop")), call: call) { [unowned self] in show($0) })
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown, ["ready": true, "botName": "Shop", "kind": "connection", "applicationName": "App", "domain": "app.example",
                               "permissions": [["kind": "address"], ["kind": "proof", "domain": "app.example"]],
                               "inputOpen": true, "processing": false, "iconVersion": shown["iconVersion"] ?? .null, "iconLoaded": .bool(shown["iconLoaded"] == true)])
    }

    private func approval(_ subject: WalletTonConnectSubject, bot: TelegramUser? = nil) -> WalletApproval {
        let approval = WalletApproval(context: context, wallet: wallet, subject: subject, bot: bot, authorize: { _ in }, cancelled: {}, closed: {})
        held.append(approval)
        return approval
    }

    private func operation(_ method: WalletContext.TonConnectOperationRequest.Method, messages: [WalletContext.TonConnectOperationRequest.Message] = [],
                           actions: [WalletContext.TonConnectOperationRequest.Action] = [], validUntil: UInt64? = nil, data: TonConnectSignDataPayload.Content? = nil, network: String = "-239") -> WalletContext.TonConnectOperationRequest {
        WalletContext.TonConnectOperationRequest(id: "1", applicationName: "App", domain: "app.example", icon: nil, method: method, messages: messages, feeNanograms: "12", validUntil: validUntil,
                                                 relayerWillSubmit: false, needsWalletStateInit: false, warnings: [], actions: actions, signData: data.map {
            WalletContext.TonConnectSignDataRequest(id: "1", applicationName: "App", domain: "app.example", icon: nil, payload: $0, address: WalletSamples.own, network: network)
        })
    }

    func testRequestToSend() throws {
        typealias Message = WalletContext.TonConnectOperationRequest.Message
        wallet.output.publish(state: WalletSamples.state(address: WalletSamples.ownForContracts, rate: WalletContext.FiatRate(unitsPerUsd: 1, unitsPerGram: 2)))
        let request = operation(.sendTransaction, messages: [
            Message(id: "a", destination: WalletSamples.ownRaw, amountNanograms: "5", payload: .comment("hello"), stateInit: nil),
            Message(id: "b", destination: "no address", amountNanograms: "6", payload: .raw("data"), stateInit: "init"),
            Message(id: "c", destination: WalletSamples.own, amountNanograms: "7", payload: .empty, stateInit: nil),
        ], actions: [
            .init(id: "1", kind: "transfer", succeeded: true, accounts: [WalletSamples.ownRaw], detailsJson: #"{"source":"\#(WalletSamples.ownRaw)","destination":"no address","value":"5","comment":"hello"}"#),
            .init(id: "2", kind: "other", succeeded: false, accounts: [], detailsJson: "no json"),
        ])
        stops.append(backend.walletRequest(approval(.operation(request)), call: call) { [unowned self] in show($0) })
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown["signing"], .null)
        XCTAssertEqual(shown["feeNanograms"], "12")
        XCTAssertEqual(shown["walletAddress"], .string(WalletSamples.own))
        XCTAssertEqual(shown["fiatRate"], .double(2))
        XCTAssertEqual(shown["fiatSymbol"], "€")
        XCTAssertEqual(shown["messages"], [
            ["id": "a", "rawDestination": .string(WalletSamples.ownRaw), "destination": .string(WalletSamples.own), "amountNanograms": "5", "stateInit": .null, "payloadKind": "comment", "payload": "hello"],
            ["id": "b", "rawDestination": "no address", "destination": "no address", "amountNanograms": "6", "stateInit": "init", "payloadKind": "raw", "payload": "data"],
            ["id": "c", "rawDestination": .string(WalletSamples.own), "destination": .string(WalletSamples.own), "amountNanograms": "7", "stateInit": .null, "payloadKind": "empty", "payload": .null],
        ])
        XCTAssertEqual(shown["actions"], [
            ["id": "1", "kind": "transfer", "succeeded": true, "source": .string(WalletSamples.own), "destination": .null, "account": .string(WalletSamples.own), "amountNanograms": "5", "comment": "hello"],
            ["id": "2", "kind": "other", "succeeded": false, "source": .null, "destination": .null, "account": .null, "amountNanograms": .null, "comment": .null],
        ])
        wallet.output.publish(state: WalletSamples.state(address: nil))
        try wait { self.shown["walletAddress"] == .null }
        XCTAssertEqual(shown["fiatRate"], .null)
    }

    func testRequestToSign() {
        let cell = TonConnectSignDataPayload.Content.cell(schema: "schema", boc: Data([1]))
        let expected: [(WalletContext.TonConnectOperationRequest, [(String, String, Int)], Value)] = [
            (operation(.signMessage, validUntil: 90), [], ["kind": "message", "validUntil": .int(90)]),
            (operation(.signMessage, validUntil: .max), [], ["kind": "message", "validUntil": .null]),
            (operation(.signData, data: .text("hello")), [], ["kind": "text", "text": "hello"]),
            (operation(.signData, data: .binary(Data([1]))), [], ["kind": "binary"]),
            (operation(.signData), [], ["kind": "binary"]),
            (operation(.signData, data: cell), [], ["kind": "binary"]),
            (operation(.signData, data: cell, network: "-3"), [("amount", "5", 1)], ["kind": "cell", "fields": [["name": "amount", "value": "5", "depth": .int(1)]]]),
        ]
        for (index, (operation, fields, signing)) in expected.enumerated() {
            var testnets: [Bool] = []
            XCTAssertEqual(LoomAppDataAccountBackend.signingPayload(operation, decode: { testnets.append($2); return fields }), signing, "\(index)")
            XCTAssertEqual(testnets, index == 5 ? [false] : index == 6 ? [true] : [], "\(index)")
        }
    }

    func testRecipientTypedAsAnAddress() throws {
        let modal = try search("  " + WalletSamples.ownForContracts + "\n")
        XCTAssertEqual(shown["address"], .string(WalletSamples.ownForContracts))
        XCTAssertEqual(shown["searchingLocal"], false)
        XCTAssertEqual(shown["resolving"], true)
        XCTAssertEqual(shown["resolveFailed"], false)
        try perform(.walletRecipient, [.int(5), "hello"])
        XCTAssertTrue(modal.currentPage === modal.screen)

        try wait { self.shown["resolving"] == false }
        XCTAssertEqual(shown["recipient"], ["address": .string(WalletSamples.ownForContracts), "displayName": .null, "peer": .null])
        try perform(.walletRecipient, [.int(5), "hello"])
        try wait { modal.currentPage !== modal.screen }
        let page = try XCTUnwrap(modal.currentPage as? LoomScreenController), draft = try XCTUnwrap(page.host() as WalletSendSession?)
        XCTAssertEqual(draft.address, WalletSamples.ownForContracts)
        draft.stateValue.with { state in
            XCTAssertEqual(state.amount, 5)
            XCTAssertEqual(state.comment, "hello")
            XCTAssertNil(state.selectedPeer)
            XCTAssertNil(state.recipientPublicKey)
        }

        try perform(.searchRecipients, [""])
        XCTAssertEqual(shown["recipient"], .null)
        XCTAssertEqual(shown["resolving"], false)
        XCTAssertEqual(shown["resolveFailed"], false)
    }

    func testWhatIsSearchedForAName() throws {
        _ = try search("")
        for (text, isName) in [("Ann", true), ("ann.ton", false), ("Ann.T.me", false), (".ton", true), ("my ann.ton", true)] {
            try perform(.searchRecipients, [.string(text)])
            XCTAssertEqual(shown["address"], .string(text))
            XCTAssertEqual(shown["searchingLocal"], .bool(isName), text)
            XCTAssertEqual(shown["searchingRemote"], .bool(isName), text)
            XCTAssertEqual(shown["resolving"], true, text)
        }
    }

    func testARecipientHasEveryFactOfTheMarkBesideTheName() throws {
        for (index, flags) in [UserInfoFlags.isScam, .isFake, .isVerified, .isPremium, [], []].enumerated() {
            let user = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), accessHash: nil, firstName: "Erin", lastName: nil, username: "erin", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
                                    flags: flags, emojiStatus: index == 4 ? PeerEmojiStatus(content: .emoji(fileId: 9), expirationDate: nil) : nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: index == 5 ? 3 : nil)
            guard case let .record(record) = WalletLookup.record(EnginePeer(user), "EQ") else { return XCTFail("no record") }
            XCTAssertEqual(["scam", "fake", "verified", "premium", "emojiStatus", "verificationIcon"].map { record[$0] }, (0 ..< 6).map { .bool($0 == index) })
        }
    }

    func testOnlyAWalletReceivesFunds() throws {
        _ = try search("")
        func received() -> [Value?] { LoomModals.controllers(in: context.window).compactMap { ($0 as? LoomScreenModal)?.screen }.filter { $0.screenId == "wallet.receive" }.map { $0.loomView?.runtime.value(of: "address") } }
        wallet.output.publish(state: WalletSamples.state(address: nil))
        try wait { self.shown["canDeposit"] == false }
        try perform(.walletReceive, [])
        XCTAssertEqual(received(), [])
        wallet.output.publish(state: WalletSamples.state())
        try wait { self.shown["canDeposit"] == true }
        try perform(.walletReceive, [])
        XCTAssertEqual(received(), [.string(WalletSamples.own)])
    }

    func testAGiftIsMovedToTheGiftsOnlyAfterAQuestion() throws {
        let previous = WalletUIHooks.shared
        WalletUIHooks.shared = nil
        XCTAssertTrue(walletRestrictsTrading)
        WalletUIHooks.install(.init(walletContext: { _ in nil }, giftReviewHeader: { _, _, _ in fatalError() }, onrampNavigation: { _, _ in nil }, syncPasscodeCredential: { _, _ in }))
        defer { WalletUIHooks.shared = previous }
        XCTAssertFalse(walletRestrictsTrading)
        _ = try search("", ["mode": WalletRecipientMode.collectible(.init(address: WalletSamples.otherRaw, name: "Rose", kind: .gift, giftSlug: "rose-1"))])
        try perform(.moveToGifts, [])
        XCTAssertEqual(LoomModals.controllers(in: context.window).compactMap { ($0 as? LoomScreenModal)?.screen.screenId }, ["wallet.giftDepositConfirmation"])
    }

    func testAWalletPageThatIsNotThereAnswersToo() throws {
        var answers: [String] = []
        call = LoomCall { event, _ in answers.append(event) }
        for (operation, arguments) in [(LoomAppDataAction.createWallet, [Value]()), (.prepareDeposit, []), (.disconnectWallet, ["1"]), (.openOnramp, []), (.submitStake, [false, .int(5), false])] { try perform(operation, arguments) }
        XCTAssertEqual(answers, ["createFailed", "moved", "disconnected", "buyResult", "stakingResult"])
        for read in [LoomAppDataRead.walletDashboard, .collectible, .transferDraft, .transferReview] { XCTAssertNotNil(features.observe(try XCTUnwrap(LoomReadRequest(read, [])), call, backend, { (_: LoomAppDataUpdate) in XCTFail("no page") })) }
    }

    private func review(_ subject: WalletTransactionSubject) throws -> WalletTransferAuthorization {
        let review = try XCTUnwrap(WalletTransferAuthorization(arguments([:], ["subject": subject])))
        held.append(review)
        stops.append(backend.observeReview(review) { [unowned self] in show($0) })
        return review
    }

    func testAReviewFollowsItsTransfer() throws {
        let hash = String(repeating: "cd", count: 32)
        let sent = WalletContext.Transaction.sample("1:ton:out:\(hash)", amount: 20, peer: .address(WalletSamples.own, domain: nil), status: .pending)
        wallet.output.publish(state: WalletSamples.state(items: [sent]))
        let review = try review(.transaction(sent))
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown["status"], "pending")
        XCTAssertEqual(shown["amount"], .int(20))
        XCTAssertEqual(shown["isSelfTransfer"], true)
        XCTAssertEqual(shown["transfer"], .null)

        let others = [WalletContext.Transaction.sample("2:ton:in:\(hash)", direction: .incoming, amount: 20, peer: .address(WalletSamples.own, domain: nil)),
                      .sample("3:ton:out:\(hash)", amount: 21, peer: .address(WalletSamples.own, domain: nil)), .sample("4:ton:out:\(hash)", amount: 20, peer: .address(WalletSamples.otherRaw, domain: nil))]
        wallet.output.publish(state: WalletSamples.state(balance: 1, items: others))
        try wait { review.state.walletState?.balance.currentValue == 1 }
        XCTAssertEqual(review.transaction?.id, sent.id)

        review.decryptionState(false, text: "opened", error: nil)
        let settled = WalletContext.Transaction.sample("5:ton:out:\(hash)", amount: 20, fee: 2, peer: .address(WalletSamples.ownForContracts, domain: nil))
        wallet.output.publish(state: WalletSamples.state(balance: 2, items: others + [settled]))
        try wait { self.shown["status"] == "completed" }
        XCTAssertEqual(review.transaction?.id, settled.id)
        XCTAssertEqual(shown["fee"], .int(2))
        XCTAssertEqual(shown["decryptedComment"], "opened")
    }

    func testAReviewStartsAgainWhenTheWalletOrTheCommentChanges() throws {
        let sent = WalletContext.Transaction.sample("1:x", comment: "sealed", encrypted: true)
        wallet.output.publish(state: WalletSamples.state(items: [sent]))
        let review = try review(.transaction(sent))
        for next in [WalletSamples.state(items: [.sample("1:x", comment: "open")]), WalletSamples.state(publicKey: "another", items: [.sample("1:x", comment: "open")])] {
            review.decryptionState(true, text: "opened", error: nil)
            XCTAssertEqual(shown["decryptedComment"], "opened")
            wallet.output.publish(state: next)
            try wait { self.shown["decryptedComment"] == .null }
            XCTAssertEqual(shown["isDecryptingComment"], false)
            XCTAssertEqual(review.transaction?.comment, "open")
        }
    }

    func testAPreviewShowsWhatWillBeSent() throws {
        wallet.output.publish(state: WalletSamples.state(balance: 50, rate: WalletContext.FiatRate(unitsPerUsd: 1.5, unitsPerGram: 2)))
        let review = try review(.preview(address: WalletSamples.otherRaw, amount: 40, sendAll: false, comment: nil, initialFee: 3))
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown["amount"], .int(40))
        XCTAssertEqual(shown["fee"], .int(3))
        XCTAssertEqual(shown["displayedFee"], .int(3))
        XCTAssertEqual(shown["direction"], "outgoing")
        XCTAssertEqual(shown["isSelfTransfer"], false)
        XCTAssertEqual(shown["fiatRate"], .double(2))
        XCTAssertEqual(shown["fiatUsdRate"], .double(1.5))
        XCTAssertEqual(shown["transfer"], ["sendAll": false, "preparedAmount": .null, "minimum": .int(100_000_000), "quota": .null])
        try wait { !self.questions.isEmpty }
        XCTAssertEqual(questions.map(\.title), ["Wallet.TransactionController.TransferFailedTitle"])
        wallet.output.publish(state: WalletSamples.state(balance: 50))
        XCTAssertEqual(try failure(of: review.prepare(address: WalletSamples.otherRaw, amount: 51, sendAll: false, comment: nil, encrypted: false, estimate: nil)), .insufficientBalance(required: 51))
        wallet.output.publish(state: WalletSamples.state(balance: 50))
        XCTAssertEqual(try failure(of: review.prepare(address: WalletSamples.otherRaw, amount: 40, sendAll: true, comment: nil, encrypted: false, estimate: nil)), .previewFailed)
    }

    func testACommentIsOpenedOnlyWithAWalletAndConsent() throws {
        let sealed = WalletContext.Transaction.sample("1:x", comment: "sealed", encrypted: true)
        wallet.output.publish(state: WalletSamples.state(address: nil))
        let review = try review(.transaction(sealed))
        try wait { review.state.walletState?.walletAddress == nil }
        review.decrypt()
        XCTAssertFalse(review.state.isDecryptingComment)
        XCTAssertNil(review.state.decryptedComment)

        wallet.output.publish(state: WalletSamples.state(items: [sealed]))
        try wait { review.state.walletState?.walletAddress != nil }
        review.decrypt()
        XCTAssertTrue(review.state.isDecryptingComment)
        try wait { self.questions.count == 2 }
        questions[1].answer(false)
        try wait { !review.state.isDecryptingComment }
        XCTAssertNil(review.state.decryptedComment)

        wallet.output.publish(state: WalletSamples.state(items: [.sample("1:x", comment: "open")]))
        try wait { review.transaction?.comment == "open" }
        review.decrypt()
        XCTAssertFalse(review.state.isDecryptingComment)
    }
}
