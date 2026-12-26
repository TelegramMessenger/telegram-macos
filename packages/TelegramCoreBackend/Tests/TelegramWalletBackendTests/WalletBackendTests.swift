import EncryptionProvider
import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
@testable import TelegramWalletBackend
@testable import WalletContext
import XCTest

final class WalletBackendTests: XCTestCase {
    private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind: NetworkEngineKind = .rust
        let datacenterId = 2
        var requestService: NetworkEngineRequestService { self }
        func makeEngine(context: MTContext) -> NetworkEngine { self }
        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}
        func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
    }

    private static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var backend: LoomAppDataAccountBackend!
    private var wallet: WalletContext!
    private var destination: TestDestination?
    private var stops: [() -> Void] = []
    private var shown: LoomRecord = [:]
    private var stakingAnswers: [[Value]] = []

    override func setUpWithError() throws {
        _ = Self.environment
        let engine = TelegramEngine(account: try account())
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        var hooks = LoomAppDataAccountHooks(visibility: .single(visibility))
        hooks.hostObject = { [unowned self] name, _ in name == "walletDestination" ? destination : nil }
        hooks.features = LoomWalletFeatures()
        backend = LoomAppDataAccountBackend(engine: engine, hooks: hooks)
        wallet = WalletContext(engine: engine, storageNamespace: "tests", applicationInForeground: .single(true), accountIsCurrent: .single(true), networkAvailable: .single(false), log: { _ in })
        let impl = wallet.impl
        Task { await impl.receiveServerWalletState(.empty(creating: false), revision: 1) }
        try wait { if case .restoring = self.wallet.stateValue.phase { false } else { true } }
    }

    override func tearDown() {
        stops.forEach { $0() }
        (stops, destination, wallet, backend, shown) = ([], nil, nil, nil, [:])
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func account() throws -> Account {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramWalletBackendTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentServer())
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let login = AccountBackupData(masterDatacenterId: 2, peerId: 1, masterDatacenterKey: Data(repeating: 0, count: 256), masterDatacenterKeyId: 1, notificationEncryptionKeyId: nil, notificationEncryptionKey: nil, additionalDatacenterKeys: [:])
        var opened: Account?
        let disposable = (manager.transaction { $0.createAuth([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { [root] record -> Signal<AccountResult, NoError> in
            guard let record else { return .complete() }
            return accountWithId(accountManager: manager, networkArguments: network, id: record.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root.path,
                                 beginWithTestingEnvironment: true, backupData: login, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { opened = $0 })
        defer { disposable.dispose() }
        try wait { opened != nil }
        return try XCTUnwrap(opened)
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }

    private func show(_ update: LoomAppDataUpdate) {
        if case let .record(fields) = update.value { shown = fields }
    }

    private let call = LoomCall { _, _ in }

    private func search(_ host: TestDestination) throws {
        destination = host
        let stop = backend.hooks.features?.observe(try XCTUnwrap(LoomReadRequest(.walletRecipients, [])), call, backend) { [unowned self] in show($0) }
        stops.append(try XCTUnwrap(stop))
    }

    private func perform(_ operation: LoomAppDataAction, _ arguments: [Value]) throws {
        XCTAssertEqual(backend.hooks.features?.perform(try XCTUnwrap(LoomActionRequest(operation, arguments)), call, backend), true)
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
        let draft = TestDraft(wallet, WalletSamples.ownRaw)
        draft.feeInput.quota = quota
        stops.append(backend.observeTransfer(draft) { [unowned self] in show($0) })
        try wait { self.shown["ready"] == true && self.shown["balance"] == .int(50) }
        XCTAssertEqual(shown["amount"], .int(30))
        XCTAssertEqual(shown["amountRevision"], .int(2))
        XCTAssertEqual(shown["minimumAmount"], .int(100_000_000))
        XCTAssertEqual(shown["gaslessMinimum"], .int(100_000_000))
        XCTAssertEqual(shown["currency"], "EUR")
        XCTAssertEqual(shown["rate"], .double(2.5))
        XCTAssertEqual(shown["scale"], .double(1))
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
        let draft = TestDraft(wallet, WalletSamples.otherRaw)
        stops.append(backend.observeTransfer(draft) { _ in })
        let info = WalletContext.WalletInfo(address: WalletSamples.own, publicKey: "made up", canSign: true)
        let order = LoomTransferOrder(address: WalletSamples.otherRaw, amount: 10, sendAll: false, comment: nil, encrypted: false, estimatedFee: nil)
        let register = try XCTUnwrap(draft.register)
        XCTAssertEqual(try failure(of: wallet.beginWalletFlow(reason: "")), .unavailable)
        XCTAssertEqual(try failure(of: register(info, PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), order, nil)), .unavailable)
        XCTAssertTrue(wallet.stateValue.pendingTransfers.isEmpty)
    }

    func testAStakeThatIsNotConfirmedIsCancelled() {
        var finished: [String?] = []
        let answers = LoomCall { [unowned self] _, values in stakingAnswers.append(values) }
        backend.submitStake(wallet, (authorize: { $0(false) }, pending: MetaDisposable(), finish: { finished.append($0) }), answers, withdraw: false, amount: 5, all: false)
        XCTAssertEqual(finished, [nil])
        XCTAssertEqual(stakingAnswers, [["cancelled", .null]])
    }

    func testHistoryRow() {
        let dashboard = TestDashboard(wallet)
        func row(_ transaction: WalletContext.Transaction) -> LoomRecord {
            guard case let .record(fields) = LoomAppDataAccountBackend.walletHistoryItem(transaction, address: WalletSamples.own, host: dashboard, avatar: { _ in "" }) else { return [:] }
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
        let request = TestApproval(wallet, botName: "Shop")
        request.connection = WalletContext.TonConnectRequest(id: "1", applicationName: "App", domain: "app.example", icon: nil, permissions: [.address, .proof("app.example")], requestsProof: true)
        stops.append(backend.walletRequest(request, call: call) { [unowned self] in show($0) })
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown, ["ready": true, "botName": "Shop", "kind": "connection", "applicationName": "App", "domain": "app.example",
                               "permissions": [["kind": "address"], ["kind": "proof", "domain": "app.example"]],
                               "inputOpen": true, "processing": false, "iconVersion": .int(3), "iconLoaded": true])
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
        let request = TestApproval(wallet)
        request.operation = operation(.sendTransaction, messages: [
            Message(id: "a", destination: WalletSamples.ownRaw, amountNanograms: "5", payload: .comment("hello"), stateInit: nil),
            Message(id: "b", destination: "no address", amountNanograms: "6", payload: .raw("data"), stateInit: "init"),
            Message(id: "c", destination: WalletSamples.own, amountNanograms: "7", payload: .empty, stateInit: nil),
        ], actions: [
            .init(id: "1", kind: "transfer", succeeded: true, accounts: [WalletSamples.ownRaw], detailsJson: #"{"source":"\#(WalletSamples.ownRaw)","destination":"no address","value":"5","comment":"hello"}"#),
            .init(id: "2", kind: "other", succeeded: false, accounts: [], detailsJson: "no json"),
        ])
        stops.append(backend.walletRequest(request, call: call) { [unowned self] in show($0) })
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

    func testRequestToSign() throws {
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
            let request = TestApproval(wallet)
            (request.operation, request.cell, shown) = (operation, fields, [:])
            let stop = backend.walletRequest(request, call: call) { [unowned self] in show($0) }
            try wait { self.shown["ready"] == true }
            stop()
            XCTAssertEqual(shown["signing"], signing, "\(index)")
            XCTAssertEqual(request.testnets, index == 5 ? [false] : index == 6 ? [true] : [], "\(index)")
        }
    }

    func testRecipientTypedAsAnAddress() throws {
        let host = TestDestination(wallet, "  " + WalletSamples.ownForContracts + "\n")
        try search(host)
        XCTAssertEqual(shown["address"], .string(WalletSamples.ownForContracts))
        XCTAssertEqual(shown["searchingLocal"], false)
        XCTAssertEqual(shown["resolving"], true)
        XCTAssertEqual(shown["resolveFailed"], false)
        try perform(.walletRecipient, [.int(5), "hello"])
        XCTAssertTrue(host.opened.isEmpty)

        try wait { self.shown["resolving"] == false }
        XCTAssertEqual(shown["recipient"], ["address": .string(WalletSamples.ownForContracts), "displayName": .null, "peer": .null])
        try perform(.walletRecipient, [.int(5), "hello"])
        XCTAssertEqual(host.opened.count, 1)
        XCTAssertEqual(host.opened.first?.address, WalletSamples.ownForContracts)
        XCTAssertEqual(host.opened.first?.typed, true)
        XCTAssertEqual(host.opened.first?.amount, 5)
        XCTAssertEqual(host.opened.first?.comment, "hello")
        XCTAssertNil(host.opened.first?.peer)
        XCTAssertNil(host.opened.first?.key)

        try perform(.searchRecipients, [""])
        XCTAssertEqual(shown["recipient"], .null)
        XCTAssertEqual(shown["resolving"], false)
        XCTAssertEqual(shown["resolveFailed"], false)
    }

    func testWhatIsSearchedForAName() throws {
        let host = TestDestination(wallet, "")
        try search(host)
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
            let user = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), accessHash: nil, firstName: "Erin", lastName: nil, username: "erin", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
                                    flags: flags, emojiStatus: index == 4 ? PeerEmojiStatus(content: .emoji(fileId: 9), expirationDate: nil) : nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: index == 5 ? 3 : nil)
            guard case let .record(record) = WalletLookup.record(EnginePeer(user), title: "Erin", address: "EQ", avatar: "peer:5") else { return XCTFail("no record") }
            XCTAssertEqual(["scam", "fake", "verified", "premium", "emojiStatus", "verificationIcon"].map { record[$0] }, (0 ..< 6).map { .bool($0 == index) })
        }
    }

    func testOnlyAWalletReceivesFunds() throws {
        let host = TestDestination(wallet, "")
        try search(host)
        wallet.output.publish(state: WalletSamples.state(address: nil))
        try wait { self.shown["canDeposit"] == false }
        try perform(.walletReceive, [])
        XCTAssertEqual(host.deposits, [])
        wallet.output.publish(state: WalletSamples.state())
        try wait { self.shown["canDeposit"] == true }
        try perform(.walletReceive, [])
        XCTAssertEqual(host.deposits, [WalletSamples.own])
        try perform(.moveToGifts, [])
        XCTAssertEqual(host.movesToGifts, 1)
    }

    private func review(_ transaction: WalletContext.Transaction?, _ change: (TestReview) -> Void = { _ in }) -> TestReview {
        let review = TestReview(wallet)
        review.transaction = transaction
        change(review)
        stops.append(backend.observeReview(review) { [unowned self] in show($0) })
        return review
    }

    func testAReviewFollowsItsTransfer() throws {
        let sent = WalletContext.Transaction.sample("pending:1", amount: 20, peer: .address(WalletSamples.own, domain: nil), status: .pending)
        wallet.output.publish(state: WalletSamples.state(items: [sent]))
        let review = review(sent)
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown["status"], "pending")
        XCTAssertEqual(shown["amount"], .int(20))
        XCTAssertEqual(shown["isSelfTransfer"], true)
        XCTAssertEqual(shown["transfer"], .null)

        let others = [WalletContext.Transaction.sample("2:x", direction: .incoming, amount: 20, peer: .address(WalletSamples.own, domain: nil)),
                      .sample("3:x", amount: 21, peer: .address(WalletSamples.own, domain: nil)), .sample("4:x", amount: 20, peer: .address(WalletSamples.otherRaw, domain: nil))]
        wallet.output.publish(state: WalletSamples.state(balance: 1, items: others))
        try wait { review.received.count > 1 }
        XCTAssertEqual(review.transaction?.id, "pending:1")

        let settled = WalletContext.Transaction.sample("5:x", amount: 20, fee: 2, peer: .address(WalletSamples.ownForContracts, domain: nil))
        wallet.output.publish(state: WalletSamples.state(balance: 2, items: others + [settled]))
        try wait { self.shown["status"] == "completed" }
        XCTAssertEqual(review.transaction?.id, "5:x")
        XCTAssertEqual(shown["fee"], .int(2))
        XCTAssertFalse(review.received.contains { $0.reset })
    }

    func testAReviewStartsAgainWhenTheWalletOrTheCommentChanges() throws {
        let sent = WalletContext.Transaction.sample("1:x", comment: "sealed", encrypted: true)
        wallet.output.publish(state: WalletSamples.state(items: [sent]))
        let review = review(sent)
        try wait { review.received.count == 1 }
        XCTAssertEqual(review.received.last?.reset, false)
        wallet.output.publish(state: WalletSamples.state(items: [.sample("1:x", comment: "open")]))
        try wait { review.received.last?.transaction?.comment == "open" }
        XCTAssertEqual(review.received.last?.reset, true)
        wallet.output.publish(state: WalletSamples.state(publicKey: "another", items: [.sample("1:x", comment: "open")]))
        try wait { review.received.count == 3 }
        XCTAssertEqual(review.received.last?.reset, true)
    }

    func testAPreviewShowsWhatWillBeSent() throws {
        wallet.output.publish(state: WalletSamples.state(balance: 50, rate: WalletContext.FiatRate(unitsPerUsd: 1.5, unitsPerGram: 2)))
        let review = review(nil) {
            ($0.isPreview, $0.subjectAmount, $0.displayedFee, $0.counterparty) = (true, 40, 3, .address(WalletSamples.otherRaw, domain: nil))
            $0.reviewState.amount = 41
        }
        try wait { self.shown["ready"] == true }
        XCTAssertEqual(shown["amount"], .int(40))
        XCTAssertEqual(shown["fee"], .int(3))
        XCTAssertEqual(shown["displayedFee"], .int(3))
        XCTAssertEqual(shown["direction"], "outgoing")
        XCTAssertEqual(shown["isSelfTransfer"], false)
        XCTAssertEqual(shown["fiatRate"], .double(2))
        XCTAssertEqual(shown["fiatUsdRate"], .double(1.5))
        XCTAssertEqual(shown["transfer"], ["sendAll": false, "preparedAmount": .int(41), "minimum": .int(100_000_000), "quota": .null])
        let prepare = try XCTUnwrap(review.prepare)
        XCTAssertEqual(try failure(of: prepare(WalletSamples.otherRaw, 51, false, nil, false, nil, nil)), .insufficientBalance(required: 51))
        XCTAssertEqual(try failure(of: prepare(WalletSamples.otherRaw, 40, true, nil, false, nil, nil)), .previewFailed)
    }

    func testACommentIsOpenedOnlyWithAWalletAndConsent() throws {
        let sealed = WalletContext.Transaction.sample("1:x", comment: "sealed", encrypted: true)
        wallet.output.publish(state: WalletSamples.state(address: nil))
        let review = review(sealed)
        try wait { review.received.count == 1 }
        review.decrypt?()
        XCTAssertEqual(review.decryptions.map(\.0), [false])
        XCTAssertEqual(review.decryptions.last?.2, .unavailable)
        XCTAssertEqual(review.authorizations, 0)

        wallet.output.publish(state: WalletSamples.state(items: [sealed]))
        try wait { review.received.count == 2 }
        review.decrypt?()
        XCTAssertEqual(review.authorizations, 1)
        XCTAssertEqual(review.decryptions.map(\.0), [false, true, false])
        XCTAssertNil(review.decryptions.last?.1)
        XCTAssertNil(review.decryptions.last?.2)

        review.transaction = .sample("1:x", comment: "open")
        review.decrypt?()
        XCTAssertEqual(review.decryptions.count, 3)
    }
}
