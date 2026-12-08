import AppKit
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import MtProtoKit
import OpenSSLEncryption
import InAppSettings
import TelegramContext
import TelegramUtils
import InlineStickers
import FetchManager
import Reactions
import DiceCache
import CaptureExclusion
import TelegramTheme
import ColorPalette
import Localization
import BuildConfig
import ChatListUI
import TelegramMediaUtils
import InputDataUI
import LoomUI

private final class LabOfflineRequestService: NetworkEngineRequestService {
    private let counter: Atomic<Int>

    init(counter: Atomic<Int>) {
        self.counter = counter
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let _ = counter.modify { $0 + 1 }
        return ActionDisposable {}
    }
}

private final class LabOfflineSession: NetworkEngineSession {
    let datacenterId: Int
    let requestService: NetworkEngineRequestService

    init(datacenterId: Int, counter: Atomic<Int>) {
        self.datacenterId = datacenterId
        self.requestService = LabOfflineRequestService(counter: counter)
    }

    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void) {
        completion()
    }
}

private final class LabOfflineEngine: NetworkEngine {
    let kind: NetworkEngineKind = .rust
    let counter: Atomic<Int>

    init(counter: Atomic<Int>) {
        self.counter = counter
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        return LabOfflineSession(datacenterId: datacenterId, counter: counter)
    }
}

private struct LabOfflineEngineFactory: NetworkEngineFactory {
    let engines: Atomic<Int>
    let requests: Atomic<Int>

    func makeEngine(context: MTContext, isAppExtension: Bool) -> NetworkEngine? {
        let _ = engines.modify { $0 + 1 }
        return LabOfflineEngine(counter: requests)
    }

    var supportsWebProxy: Bool { true }
}

enum LabAccount {
    static let selfId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_101))

    private(set) static var context: LabAccountContext?
    static var splitState: SplitViewState = .dual
    static var appConfiguration = AppConfiguration.defaultValue
    private static var seeded: [Peer] = []
    private static let engines = Atomic<Int>(value: 0)
    private static let requests = Atomic<Int>(value: 0)

    static var account: Account {
        guard let account = context?.account else {
            fatalError("LabAccount.open() was not called (add prepare: LabAccount.open to the scene)")
        }
        return account
    }

    static let me = TelegramUser(id: selfId, accessHash: nil, firstName: "Lab", lastName: "User", username: nil, phone: "15550100", photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    static func seed(_ peers: [Peer]) {
        seeded.append(contentsOf: peers)
    }

    static func open() {
        guard context == nil else { return }
        let root = NSTemporaryDirectory() + "screen-lab-account-\(getpid())"
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        atexit_b { try? FileManager.default.removeItem(atPath: root) }
        let logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        installUtilsHooks()

        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let deadProxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16))!)
        let networkArguments = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "screen-lab", voipMaxLayer: 92, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: "Screen Lab", useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: LabOfflineEngineFactory(engines: engines, requests: requests))
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let peers = seeded

        let prepare = accountManager.transaction { transaction -> AccountRecordId in
            transaction.updateSharedData(SharedDataKeys.proxySettings, { _ in
                PreferencesEntry(ProxySettings(enabled: true, servers: [deadProxy], activeServer: deadProxy, useForCalls: false))
            })
            transaction.updateSharedData(SharedDataKeys.networkEngineSettings, { _ in
                PreferencesEntry(NetworkEngineSettings(engine: .rust))
            })
            let attributes: [TelegramAccountManagerTypes.Attribute] = [.environment(AccountEnvironmentAttribute(environment: .test)), .sortOrder(AccountSortOrderAttribute(order: 0))]
            let id = transaction.createRecord(attributes)
            transaction.updateRecord(id, { _ in AccountRecord(id: id, attributes: attributes, temporarySessionId: nil) })
            transaction.setCurrentId(id)
            return id
        }
        |> mapToSignal { id -> Signal<AccountRecordId, NoError> in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction -> AccountRecordId in
                    transaction.updatePeersInternal([LabAccount.me] + peers, update: { _, updated in updated })
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: selfId, state: nil, invalidatedChannels: []))
                    return id
                }
            }
            |> take(1)
        }
        |> mapToSignal { id -> Signal<AccountResult, NoError> in
            accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: auxiliary)
        }
        |> deliverOnMainQueue

        var opened: Account?
        let disposable = prepare.start(next: { result in
            if case let .authorized(account) = result {
                opened = account
            }
        })
        guard Measure.spin(until: { opened != nil }, timeout: 30), let account = opened else {
            fatalError("lab account did not open")
        }
        guard engines.with({ $0 }) > 0 else {
            fatalError("lab account: the network did not use the offline engine")
        }
        disposable.dispose()
        let window = Window(contentRect: NSMakeRect(-14000, -14000, 10, 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        context = LabAccountContext(account: account, window: window, accountManager: accountManager)
        Measure.pump(1)
    }

    private static func installUtilsHooks() {
        func first(_ value: String) -> String {
            String(value[value.startIndex ..< value.index(after: value.startIndex)]).uppercased()
        }
        func letters(_ peer: Peer) -> [String] {
            if let user = peer as? TelegramUser {
                if let firstName = user.firstName, let lastName = user.lastName, !firstName.isEmpty, !lastName.isEmpty {
                    return [first(firstName), first(lastName)]
                } else if let firstName = user.firstName, !firstName.isEmpty {
                    return [first(firstName)]
                } else if let lastName = user.lastName, !lastName.isEmpty {
                    return [first(lastName)]
                }
                let name = L.peer.deletedUser
                return name.isEmpty ? [] : [first(name)]
            }
            let title = peer.debugDisplayTitle
            return title.isEmpty ? [] : [first(title)]
        }
        TelegramUtilsHooks.install(TelegramUtilsHooks(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.debugDisplayTitle }, peerLetters: letters, peerIsForum: { $0.isForumOrMonoForum }, peerCompactTitle: { $0.debugDisplayTitle }, repliesPeerId: { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(708513)) }, topicFile: { title, color, general in
            ForumUI.makeIconFile(title: title, iconColor: color, isGeneral: general)
        }, topicImage: { title, backgroundColors, strokeColors in
            makeTopicIcon(title, bgColors: backgroundColors, strokeColors: strokeColors)
        }, generalTopicImage: { resource, scale in
            makeGeneralTopicIcon(resource, scale: scale)
        }))
        MediaRenderHooks.install(MediaRenderHooks(themePreview: { _, _, _ in
            generateImage(NSMakeSize(1, 1), contextGenerator: { size, ctx in ctx.clear(NSRect(origin: .zero, size: size)) })!
        }, drawBackground: { _, _, _, _, _ in
        }, topicIcon: { size, backgroundColors, strokeColors, title in
            generateTopicIcon(size: size, backgroundColors: backgroundColors, strokeColors: strokeColors, title: title)
        }, diceCache: {
            nil
        }))
    }
}

final class LabSharedAccountContext: SharedAccountContextProtocol {
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?

    init(accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.accountManager = accountManager
    }

    var appEncryptionValue: AppEncryptionParameters { fatalError("lab") }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { fatalError("lab") }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { fatalError("lab") }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) { fatalError("lab") }
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { fatalError("lab") }
    var hasActiveCall: Bool { false }
    func dropCrossCall() { fatalError("lab") }
    func endCurrentCall() -> Signal<Bool, NoError> { fatalError("lab") }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { fatalError("lab") }
    func updateStatusBarImage(_ image: NSImage?) { fatalError("lab") }
}

final class LabAccountContext: AccountContextProtocol {
    let account: Account
    let window: Window
    let sharedContext: LabSharedAccountContext
    let engine: TelegramEngine
    lazy var diceCache = DiceCache(postbox: account.postbox, engine: engine)
    var isInGlobalSearch = false
    var contentConfig = ContentSettingsConfiguration.default

    init(account: Account, window: Window, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.account = account
        self.window = window
        self.sharedContext = LabSharedAccountContext(accountManager: accountManager)
        self.engine = TelegramEngine(account: account)
    }

    var peerId: PeerId { account.peerId }
    var myPeer: Peer? { LabAccount.me }
    var isPremium: Bool { ProcessInfo.processInfo.environment["SCREENLAB_PREMIUM"] == "1" }
    var isSupport: Bool { false }
    var isExternal: Bool { true }
    var timeDifference: TimeInterval { 0 }
    var isFrozen: Bool { false }
    var isCurrent: Bool { true }
    var debug: Bool { false }
    var premiumIsBlocked: Bool { false }
    func isLite(_ key: LiteModeKey) -> Bool { false }

    var appConfiguration: AppConfiguration { LabAccount.appConfiguration }
    var limitConfiguration: LimitsConfiguration { .defaultValue }
    var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }
    var meUrlDisplayPrefix: String { "t.me/" }
    var meUrlHost: String { "t.me" }
    var layout: SplitViewState { LabAccount.splitState }
    var timestamp: Int32 { Int32(Date().timeIntervalSince1970) }
    var contentSettings: ContentSettings { .default }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }
    let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true)
    var bindings: AccountContextBindings { fatalError("lab") }
    lazy var peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(engine, account: account)
    lazy var premiumLimits: PremiumLimitConfig = PremiumLimitConfig(appConfiguration: LabAccount.appConfiguration)
    var premiumOrder: PremiumPromoOrder { fatalError("lab") }
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var globalLocationId: ChatLocation? { fatalError("lab") }
    let captureExclusionManager = CaptureExclusionManager()
    var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { .single([]) }
    var layoutValue: Signal<SplitViewState, NoError> { .single(LabAccount.splitState) }
    var stickerSettings: StickerSettings { .defaultSettings }
    var emojiGameInfo: EmojiGameInfo { fatalError("lab") }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput {
        guard case let .peer(peerId) = location else { fatalError("lab") }
        return .peer(peerId: peerId, threadId: nil)
    }
    var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}
    func checkFirstRecentlyForDuplicate(peerId: PeerId) {}
    lazy var inlinePacksContext: InlineStickersContext = InlineStickersContext(postbox: account.postbox, engine: engine)
    var giftAuctionsManager: GiftAuctionsManager { fatalError("lab") }
    var privacy: Signal<AccountPrivacySettings?, NoError> { fatalError("lab") }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError("lab") }
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) { fatalError("lab") }
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError("lab") }
    func marketComission(_ currency: CurrencyAmount.Currency) -> Double { fatalError("lab") }
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { [] }
    var temporaryPassword: String? { fatalError("lab") }
    func setTemporaryPwd(_ password: String) { fatalError("lab") }
    func resetTemporaryPwd() { fatalError("lab") }
    lazy var fetchManager: FetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: nil)
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError("lab") }
    lazy var starsContext: StarsContext = engine.payments.peerStarsContext()
    lazy var tonContext: StarsContext = engine.payments.peerTonContext()
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError("lab") }
    lazy var reactions: Reactions = Reactions(engine)
    var activeSessionsContext: ActiveSessionsContext { fatalError("lab") }
    var blockedPeersContext: BlockedPeersContext { fatalError("lab") }
    var webSessions: WebSessionsContext { fatalError("lab") }
    var hasPassportSettings: Promise<Bool> { fatalError("lab") }
    var isKeyWindow: Signal<Bool, NoError> { .single(true) }
}

extension LabAccountContext: LoomUIContextProviding {
    var loomUI: LoomUIEnvironment { LabLoom.environment }
}

extension LabAccountContext: ReactionsContextProviding {}
extension LabAccountContext: DiceCacheContextProviding {}
extension LabAccountContext: InlineStickersContextProviding {}
