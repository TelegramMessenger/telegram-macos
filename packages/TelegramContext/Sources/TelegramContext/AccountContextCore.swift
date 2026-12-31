import ColorPalette
import Foundation
import InAppSettings
import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramCore

public struct AccountContextInitialData {
    public let isPremium: Bool
    public let appConfiguration: LaunchAppConfiguration

    public init(isPremium: Bool, appConfiguration: LaunchAppConfiguration) {
        self.isPremium = isPremium
        self.appConfiguration = appConfiguration
    }
}

private final class AccountMainQueueContexts {
    let hostWindow: PlatformWindow
    var bindings = AccountContextBindings()
    private let engine: TelegramEngine
    lazy var blockedPeersContext = BlockedPeersContext(account: engine.account, subject: .blocked)
    lazy var storiesBlockedPeersContext = BlockedPeersContext(account: engine.account, subject: .stories)
    lazy var activeSessionsContext: ActiveSessionsContext = engine.privacy.activeSessions()
    lazy var webSessions: WebSessionsContext = engine.privacy.webSessions()

    init(engine: TelegramEngine, window: PlatformWindow) {
        self.engine = engine
        hostWindow = window
    }
}

open class AccountContextCore<Shared: SharedAccountContextProtocol> {
    public let sharedContext: Shared
    public let account: Account
    public var hostWindow: PlatformWindow { mainQueueContexts.hostWindow }
    public let engine: TelegramEngine
    public let isSupport: Bool
    public let isExternal: Bool
    public let subscriptions = DisposableSet()
    private let mainQueueContextsValue: Atomic<AccountMainQueueContexts?>
    private var mainQueueContexts: AccountMainQueueContexts { mainQueueContextsValue.with { $0! } }
    public var bindings: AccountContextBindings {
        get { mainQueueContexts.bindings }
        set { mainQueueContexts.bindings = newValue }
    }

    private let timeDifferenceCache = ServerTimeDifferenceCache()
    public var timeDifference: TimeInterval { timeDifferenceCache.value(read: { account.network.globalTime }) }
    public private(set) var isPremium = false
    public private(set) var myPeer: EngineRawPeer?
    public private(set) var autologinToken: String?
    public private(set) var audioTranscriptionTrial: AudioTranscription.TrialState = .defaultValue
    public var peerId: EnginePeer.Id { account.peerId }

    private let limitConfigurationValue = Atomic(value: LimitsConfiguration.defaultValue)
    private let appConfigurationValue = Atomic(value: AppConfiguration.defaultValue)
    private let contentSettingsValue = Atomic(value: ContentSettings.default)
    private let autoplayMediaValue = Atomic(value: AutoplayMediaPreferences.defaultSettings)
    private let stickerSettingsValue = Atomic(value: StickerSettings.defaultSettings)
    public var limitConfiguration: LimitsConfiguration { limitConfigurationValue.with { $0 } }
    public var appConfiguration: AppConfiguration { appConfigurationValue.with { $0 } }
    public var contentSettings: ContentSettings { contentSettingsValue.with { $0 } }
    public var autoplayMedia: AutoplayMediaPreferences { autoplayMediaValue.with { $0 } }
    public var stickerSettings: StickerSettings { stickerSettingsValue.with { $0 } }

    public let cancelGlobalSearch: ValuePromise<Bool> = ValuePromise(ignoreRepeated: false)
    public var isInGlobalSearch = false

    public var layout: LoomSplitState = .none {
        didSet { layoutHandler.set(layout) }
    }
    private let layoutHandler: ValuePromise<LoomSplitState> = ValuePromise(ignoreRepeated: true)
    public var layoutValue: Signal<LoomSplitState, NoError> { layoutHandler.get() }

    private let isKeyWindowValue: ValuePromise<Bool> = ValuePromise(ignoreRepeated: true)
    public var isKeyWindow: Signal<Bool, NoError> { isKeyWindowValue.get() |> deliverOnMainQueue }
    private var keyWindowObservation: PlatformObservation?

    public private(set) var recentlyPeerUsed: [EnginePeer.Id] = [] {
        didSet { recentPeers.set(recentlyPeerUsed) }
    }
    private let recentPeers = ValuePromise<[EnginePeer.Id]>([])
    open var recentlyUserPeerIds: Signal<[EnginePeer.Id], NoError> { recentPeers.get() }

    private var peerNameColorsValue: PeerNameColors?
    public var peerNameColors: PeerNameColors {
        peerNameColorsValue ?? PeerNameColors(colors: [:], darkColors: [:], displayOrder: [], profileColors: [:], profileDarkColors: [:], profilePaletteColors: [:], profilePaletteDarkColors: [:], profileStoryColors: [:], profileStoryDarkColors: [:], profileDisplayOrder: [], nameColorsChannelMinRequiredBoostLevel: [:], nameColorsGroupMinRequiredBoostLevel: [:])
    }

    #if !SHARE
    public let starsContext: StarsContext
    public let tonContext: StarsContext
    public let starsSubscriptionsContext: StarsSubscriptionsContext
    public let peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager
    public private(set) lazy var giftAuctionsManager = GiftAuctionsManager(account: account)
    public private(set) var reactionSettings: ReactionSettings = .default
    public private(set) var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) = ([], (0, 0))

    public let mediaContentSettings = ValuePromise<ContentSettingsConfiguration>(.default)
    public var contentConfig: ContentSettingsConfiguration = .default {
        didSet { mediaContentSettings.set(contentConfig) }
    }

    private let emojiGameInfoValue: Atomic<EmojiGameInfo> = Atomic(value: .unavailable)
    public var emojiGameInfo: EmojiGameInfo { emojiGameInfoValue.with { $0 } }

    public var blockedPeersContext: BlockedPeersContext { mainQueueContexts.blockedPeersContext }
    public var storiesBlockedPeersContext: BlockedPeersContext { mainQueueContexts.storiesBlockedPeersContext }
    public var activeSessionsContext: ActiveSessionsContext { mainQueueContexts.activeSessionsContext }
    public var webSessions: WebSessionsContext { mainQueueContexts.webSessions }

    private let cloudThemes = AccountCloudThemes()
    public var cloudThemeList: Signal<[TelegramTheme], NoError> { cloudThemes.get() }

    public var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: appConfiguration) }
    public var premiumOrder: PremiumPromoOrder { PremiumPromoOrder(appConfiguration: appConfiguration) }
    public var premiumIsBlocked: Bool { PremiumLimitConfig.isPurchaseBlocked(in: appConfiguration) }

    public func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext {
        switch currency {
        case .stars: return starsContext
        case .ton: return tonContext
        }
    }
    #endif

    public var isFrozen: Bool { appConfiguration.getGeneralValue("freeze_since_date", orElse: 0) != 0 }
    public var meUrlPrefix: String { appConfiguration.getStringValue("me_url_prefix", orElse: "https://t.me/") }
    public var meUrlDisplayPrefix: String {
        let prefix = meUrlPrefix
        return prefix.range(of: "://").map { String(prefix[$0.upperBound...]) } ?? prefix
    }
    public var meUrlHost: String {
        let prefix = meUrlDisplayPrefix
        return prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
    }

    public var timestamp: Int32 {
        let time = Date().timeIntervalSince1970 + timeDifference
        guard time.isFinite, time > Double(Int32.min), time < Double(Int32.max) else { return Int32(clamping: Int64(Date().timeIntervalSince1970)) }
        return Int32(time)
    }

    public init(engine: TelegramEngine, sharedContext: Shared, window: PlatformWindow, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil,
                walletAvailability: ValuePromise<Bool>? = nil, configurationChanged: @escaping (AppConfiguration) -> Void = { _ in }) {
        let account = engine.account
        self.sharedContext = sharedContext
        self.account = account
        self.engine = engine
        self.isSupport = isSupport
        self.isExternal = isExternal
        mainQueueContextsValue = Atomic(value: AccountMainQueueContexts(engine: engine, window: window))
        engine.feed.resumeEventReporting()
        #if !SHARE
        peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(engine, account: account)
        starsContext = engine.payments.peerStarsContext()
        tonContext = engine.payments.peerTonContext()
        starsSubscriptionsContext = engine.payments.peerStarsSubscriptionsContext(starsContext: starsContext)
        #endif

        if let initialData {
            isPremium = initialData.isPremium
            if let configuration = initialData.appConfiguration.value { _ = appConfigurationValue.swap(configuration) }
        }
        observeConfiguration(initialData?.appConfiguration, walletAvailability, configurationChanged)
        observePeer()
        observePreferences()
        observeWindow()
    }

    deinit {
        cleanupCore()
        Queue.mainQueue().async { [mainQueueContextsValue] in _ = mainQueueContextsValue.swap(nil) }
    }

    open func cleanup() { cleanupCore() }

    private func cleanupCore() {
        subscriptions.dispose()
        keyWindowObservation?.cancel()
        keyWindowObservation = nil
        #if !SHARE
        cloudThemes.clear()
        #endif
    }

    private func observeConfiguration(_ initial: LaunchAppConfiguration?, _ walletAvailability: ValuePromise<Bool>?, _ changed: @escaping (AppConfiguration) -> Void) {
        subscriptions.add(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.Limits()).start(next: { [limitConfigurationValue] limits in
            _ = limitConfigurationValue.swap(limits._asLimits())
        }))
        let entries = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
        subscriptions.add(LaunchAppConfiguration.observe(entries, initial: initial, walletAvailability: walletAvailability, updateConfiguration: { [appConfigurationValue] configuration in
            _ = appConfigurationValue.swap(configuration)
            changed(configuration)
        }, updateContentSettings: { [contentSettingsValue] in _ = contentSettingsValue.swap($0) }))
        #if !SHARE
        subscriptions.add(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame()).start(next: { [emojiGameInfoValue] in _ = emojiGameInfoValue.swap($0) }))
        #endif
        subscriptions.add((engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.Links()) |> deliverOnMainQueue).start(next: { [weak self] links in
            self?.autologinToken = links.autologinToken
        }))
    }

    private func observePeer() {
        subscriptions.add(observeAccountPeer(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)), trial: { [engine] in
            engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.AudioTranscriptionTrial())
        }, updatePeer: { [weak self] peer, premium in
            self?.myPeer = peer
            self?.isPremium = premium
        }, updateTrial: { [weak self] in self?.audioTranscriptionTrial = $0 }))
        subscriptions.add(combineLatest(queue: .mainQueue(), engine.accountData.observeAvailableColorOptions(scope: .profile), engine.accountData.observeAvailableColorOptions(scope: .replies)).start(next: { [weak self] profile, replies in
            self?.peerNameColorsValue = .with(availableReplyColors: replies, availableProfileColors: profile)
        }))
    }

    private func observePreferences() {
        #if !SHARE
        cloudThemes.observe(engine.themes.themes(accountManager: sharedContext.accountManager))
        subscriptions.add((engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.reactionSettings)) |> deliverOnMainQueue).start(next: { [weak self] entry in
            self?.reactionSettings = entry?.get(ReactionSettings.self) ?? .default
        }))
        #endif
        subscriptions.add(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.autoplayMedia)).start(next: { [autoplayMediaValue] entry in
            _ = autoplayMediaValue.swap(entry?.get(AutoplayMediaPreferences.self) ?? .defaultSettings)
        }))
        subscriptions.add(InAppSettings.stickerSettings(engine: engine).start(next: { [stickerSettingsValue] in _ = stickerSettingsValue.swap($0) }))

        var previousCount: Int?
        subscriptions.add(engine.peers.updatedChatListFilters().start(next: { [engine] filters in
            defer { previousCount = filters.count }
            guard let previousCount, filters.count > previousCount, filters.count > 3 else { return }
            _ = updateChatListFolderSettings(engine, { $0.interacted ? $0 : $0.with(\.sidebar, true) }).start()
        }))
    }

    private func observeWindow() {
        let names = [PlatformApplicationEvent.windowDidBecomeKey, .windowDidResignKey].map(Platform.current.application.notification)
        keyWindowObservation = NotificationCenter.default.observe(names, object: hostWindow) { [weak self] in
            if let self { isKeyWindowValue.set(hostWindow.isKeyWindow) }
        }
    }

    #if !SHARE
    public func observePremiumProducts(_ products: Signal<[InAppPurchaseProduct], NoError>) {
        subscriptions.add((combineLatest(engine.payments.premiumGiftCodeOptions(peerId: nil), products) |> map { options, products in
            let gifts = options.map { option in PremiumGiftProduct(giftOption: option, storeProduct: products.first { $0.id == option.storeProductId }) }
            if let product = products.first(where: { $0.id == "org.telegram.telegramPremium.monthly" }) {
                return (gifts, (product.priceCurrencyAndAmount.amount, product.priceValue))
            } else if let option = options.first(where: { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" }) {
                return (gifts, (option.amount / Int64(option.months), NSDecimalNumber(value: 1)))
            }
            return (gifts, (1, NSDecimalNumber(value: 1)))
        } |> deliverOnMainQueue).start(next: { [weak self] in self?.premiumProductsAndPrice = $0 }))
    }
    #endif

    public func isLite(_ key: LiteModeKey = .any) -> Bool {
        #if !SHARE
        return sharedContext.isLite(key)
        #else
        return false
        #endif
    }

    public func addRecentlyUsedPeer(peerId: EnginePeer.Id) {
        recentlyPeerUsed = [peerId] + recentlyPeerUsed.filter { $0 != peerId }
    }

    public func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput {
        switch location {
        case let .peer(peerId): return .peer(peerId: peerId, threadId: nil)
        case let .thread(data):
            if data.isForumPost || data.peerId.namespace != Namespaces.Peer.CloudChannel || data.isMonoforumPost {
                return .peer(peerId: data.peerId, threadId: data.threadId)
            }
            return .thread(peerId: data.peerId, threadId: data.threadId, data: thread(contextHolder, data).state)
        }
    }

    public func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError> {
        guard case let .thread(data) = location else { return .single(nil) }
        if data.isForumPost {
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId))
                |> map { info in info.map { EngineMessage.Id(peerId: data.peerId, namespace: Namespaces.Message.Cloud, id: $0.maxOutgoingReadId) } }
        }
        guard data.peerId.namespace == Namespaces.Peer.CloudChannel else { return .single(nil) }
        return thread(contextHolder, data).maxReadOutgoingMessageId
    }

    public func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> {
        switch location {
        case let .peer(peerId): return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId, handleThreads: false))
        case let .thread(data):
            if data.isForumPost {
                return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId)) |> map { Int($0?.incomingUnreadCount ?? 0) }
            }
            guard data.peerId.namespace == Namespaces.Peer.CloudChannel else { return .single(0) }
            return thread(contextHolder, data).unreadCount
        }
    }

    open func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index) {
        switch location {
        case .peer: _ = engine.messages.applyMaxReadIndexInteractively(index: messageIndex).start()
        case let .thread(data): thread(contextHolder, data).applyMaxReadIndex(messageIndex: messageIndex)
        }
    }

    private func thread(_ holder: Atomic<ChatLocationContextHolder?>, _ data: ChatReplyThreadMessage) -> ReplyThreadHistoryContext {
        holder.modify { [account] current in
            current as? ReplyThreadHistoryContext ?? ReplyThreadHistoryContext(account: account, peerId: data.peerId, data: data)
        } as! ReplyThreadHistoryContext
    }
}

extension ReplyThreadHistoryContext: ChatLocationContextHolder {}

final class ServerTimeDifferenceCache {
    private let lock = NSLock(), ttl: TimeInterval
    private var cached: (value: TimeInterval, updatedAt: TimeInterval) = (0, -.infinity)

    init(ttl: TimeInterval = 5) { self.ttl = ttl }

    func value(now: TimeInterval = PlatformClock.now, read: () -> TimeInterval, local: () -> TimeInterval = { Date().timeIntervalSince1970 }) -> TimeInterval {
        if let value = lock.withLock({ now - cached.updatedAt < ttl ? cached.value : nil }) { return value }
        let time = read()
        let next = time > 0 ? floor(time - local()) : nil
        return lock.withLock {
            cached = (next ?? cached.value, now)
            return cached.value
        }
    }
}

public func stickerPackContents(_ reference: StickerPackReference, engine: TelegramEngine) -> Signal<(info: StickerPackCollectionInfo, items: [StickerPackItem])?, NoError> {
    engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> mapToSignal { pack -> Signal<(info: StickerPackCollectionInfo, items: [StickerPackItem])?, NoError> in
        switch pack {
        case .fetching: return .complete()
        case .none: return .single(nil)
        case let .result(info, items, _): return .single((info._parse(), items))
        }
    }
}

public func installStickerPack(_ reference: StickerPackReference, engine: TelegramEngine) -> Signal<EngineItemCollectionId, Void> {
    stickerPackContents(reference, engine: engine) |> take(1) |> castError(Void.self) |> mapToSignal { pack -> Signal<EngineItemCollectionId, Void> in
        guard let pack else { return .fail(Void()) }
        return engine.stickers.addStickerPackInteractively(info: pack.info, items: pack.items) |> map { _ in pack.info.id } |> castError(Void.self)
    }
}
