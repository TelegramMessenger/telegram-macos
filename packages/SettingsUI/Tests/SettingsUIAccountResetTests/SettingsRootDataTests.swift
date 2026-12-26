import BuildConfig
import ChatModeTypes
import ColorPalette
import Foundation
import InAppSettings
import LoomCore
import LoomUI
import NetworkPrimitives
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import XCTest
@testable import SettingsUI
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

final class SettingsRootDataTests: XCTestCase {
    private let server = SilentServer()
    private var context: OfflineContext?
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-" + UUID().uuidString).path
    private let password = TwoStepVeriticationAccessConfiguration.set(hint: "", hasRecoveryEmail: false, hasSecureValues: true, pendingResetTimestamp: nil)

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(atPath: root) }
        super.tearDown()
    }

    func testPrivacySettingsDoNotWaitForTheServerAfterARefresh() throws {
        let data = SettingsRootData(context: try openContext())
        data.start()
        data.refresh()
        var answered = false
        let disposable = (data.privacySettings |> take(1) |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { disposable.dispose() }
        wait { answered }
    }

    func testARefreshKeepsWhatIsKnownUntilTheServerAnswers() throws {
        SettingsHooks.install(.placeholder)
        let data = SettingsRootData(context: try openContext())
        server.days = 10
        var open: [SettingsRootSource] = [], reopened: [SettingsRootSource] = []
        data.start()
        let first = data.source.start(next: { open.append($0) })
        defer { first.dispose() }
        wait { open.last?.privacy != nil && open.last?.hasPassport == true }
        let privacy = try XCTUnwrap(open.last?.privacy), known = open.count - 1

        server.days = nil
        data.refresh()
        let second = data.source.start(next: { reopened.append($0) })
        defer { second.dispose() }
        wait { !reopened.isEmpty }
        for source in open[known...] + reopened {
            guard case let .privacy(initial, twoStep) = SettingsRootAction.resolve("privacy", source: source) else { return XCTFail("The Privacy page has to open") }
            XCTAssertEqual(initial, privacy)
            XCTAssertEqual(twoStep, password)
            XCTAssertTrue(source.hasPassport)
        }

        server.days = 20
        wait { open.last?.privacy?.accountRemovalTimeout == 20 * 86400 }
    }

    func testAChangeWinsOverAnOlderAnswerAndANewAnswerWinsOverTheChange() throws {
        let context = try openContext(), data = SettingsRootData(context: context)
        server.days = 10
        var values: [Int32] = []
        data.start()
        let disposable = (data.privacySettings |> deliverOnMainQueue).start(next: { if let value = $0 { values.append(value.accountRemovalTimeout / 86400) } })
        defer { disposable.dispose() }
        wait { values == [10] }

        server.days = nil
        data.refresh()
        data.updatePrivacySettings { $0.accountRemovalTimeout = 15 * 86400 }
        wait { values.last == 15 }
        server.days = 20
        var answered = false
        let later = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { _ in answered = true })
        defer { later.dispose() }
        wait { answered }
        XCTAssertEqual(values, [10, 15])

        server.days = 30
        data.refresh()
        wait { values.last == 30 }
        XCTAssertEqual(values, [10, 15, 30])
    }

    private func wait(line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Nothing came in 10 seconds", line: line) }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    private func openContext() throws -> OfflineContext {
        UITestBootstrap.install()
        initializeAccountManagement()
        let logger = Logger(rootPath: "", basePath: ""), root = root
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "SettingsUITests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let ready = expectation(description: "Open the account")
        var opened: Account?
        let disposable = (manager.transaction { $0.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { account in
            opened = account
            ready.fulfill()
        })
        wait(for: [ready], timeout: 30)
        disposable.dispose()
        let context = OfflineContext(try XCTUnwrap(opened), manager)
        self.context = context
        return context
    }
}

private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust, datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    var days: UInt32? {
        didSet {
            guard let days else { return }
            waiting.forEach { answer($0, days) }
            waiting = []
        }
    }
    private var waiting: [NetworkEngineRequest] = []

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        DispatchQueue.main.async { [self] in
            if let days { answer(request, days) } else { waiting.append(request) }
        }
        return EmptyDisposable
    }

    private func answer(_ request: NetworkEngineRequest, _ days: UInt32) {
        let none: [UInt32] = [0x1cb5c415, 0], answers: [UInt32: [UInt32]] = [
            0x548a30f5: [0x957b50fb, 6, 0xd45ab096, 0, 0, 0, 0xd45ab096, 0x004a8537, 0], 0xdadbc950: [0x50a04e45] + none + none + none,
            0x08fc711d: [0xb8d0afdf, days], 0xeb2b4cf6: [0xfe41b34f, 0], 0x658b7188: [0x43b46b20, 0],
        ]
        guard let words = answers.first(where: { request.payload.starts(with: Self.bytes([$0.key])) })?.value, let result = request.parse(Self.bytes(words)) else { return }
        Queue.concurrentDefaultQueue().async {
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
    }

    private static func bytes(_ words: [UInt32]) -> Data { Data(words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }) }
}

private final class OfflineContext: AccountContextProtocol, SharedAccountContextProtocol {
    let account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>, cancelGlobalSearch = ValuePromise<Bool>(false), globalPeerHandler = Promise<ChatLocation?>(nil), globalForumId = ValuePromise<PeerId?>(nil)
    lazy var engine = TelegramEngine(account: account)
    lazy var starsContext = engine.payments.peerStarsContext()
    lazy var tonContext = engine.payments.peerTonContext()
    lazy var activeSessionsContext = engine.privacy.activeSessions()
    lazy var webSessions = engine.privacy.webSessions()
    var contentConfig = ContentSettingsConfiguration.default, isInGlobalSearch = false, callStatusBarMenuItems: (() -> [ContextMenuItem])?
    init(_ account: Account, _ manager: AccountManager<TelegramAccountManagerTypes>) { (self.account, accountManager) = (account, manager) }

    var sharedContext: OfflineContext { self }; var peerId: PeerId { account.peerId }; var myPeer: Peer? { nil }; var hostWindow: PlatformWindow { fatalError() }; var bindings: AccountContextBindings { fatalError() }
    var isPremium: Bool { false }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isFrozen: Bool { false }; var debug: Bool { false }; var premiumIsBlocked: Bool { false }; var hasActiveCall: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var appConfiguration: AppConfiguration { .defaultValue }; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "" }; var meUrlDisplayPrefix: String { "" }; var meUrlHost: String { "" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }; var isKeyWindow: Signal<Bool, NoError> { .single(true) }
    var contentSettings: ContentSettings { .default }; var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }; var cloudThemeList: Signal<[TelegramTheme], NoError> { .single([]) }; var globalLocationId: ChatLocation? { nil }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }; var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }
    var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }; var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }; var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}; func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}; func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
}
