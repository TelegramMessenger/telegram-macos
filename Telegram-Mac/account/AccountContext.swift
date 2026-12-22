import Foundation
import AppKit
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import LoomAppKit; import Colors; import FoundationUtils
import InAppSettings
import ThemeSettings
#if !SHARE
import TelegramMedia
import TelegramContext
import TelegramTheme
import InlineStickerLayer
import ChatHistoryModel
import TelegramHelpers
import TelegramCallsCore
import ChatHeaderPanels
import ChatMessageContent
import ChatModeTypes
import TelegramUtils
import WalletContext
import WalletUI
import HTMLBubbles
import LoomStore
import TelegramCoreBackend
#else
import TelegramContextShare
#endif
#if !SHARE
import HiddenChats
import DataUsageUI
import ChatListUI
#endif

private var lastTimeFreeSpaceNotified: TimeInterval?

#if !SHARE
private final class AccountMainQueueContexts {
    private let account: Account
    private let engine: TelegramEngine
    lazy var blockedPeersContext: BlockedPeersContext = BlockedPeersContext(account: self.account, subject: .blocked)
    lazy var storiesBlockedPeersContext: BlockedPeersContext = BlockedPeersContext(account: self.account, subject: .stories)
    lazy var activeSessionsContext: ActiveSessionsContext = self.engine.privacy.activeSessions()
    lazy var webSessions: WebSessionsContext = self.engine.privacy.webSessions()
    
    init(account: Account, engine: TelegramEngine) {
        self.account = account
        self.engine = engine
    }
}

private final class AccountMainQueueContextsOwner {
    private var contexts: AccountMainQueueContexts?

    init(_ contexts: AccountMainQueueContexts) {
        self.contexts = contexts
    }

    var value: AccountMainQueueContexts {
        return self.contexts!
    }

    func releaseOnMainQueue() {
        Queue.mainQueue().async {
            self.contexts = nil
        }
    }
}
#endif

struct AccountContextInitialData {
    let isPremium: Bool
    let appConfiguration: LaunchAppConfiguration

    static func read(_ transaction: Transaction, peerId: PeerId) -> AccountContextInitialData {
        let isPremium = (transaction.getPeer(peerId) as? TelegramUser)?.flags.contains(.isPremium) ?? false
        let appConfiguration = LaunchAppConfiguration(entry: transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration))
        return AccountContextInitialData(isPremium: isPremium, appConfiguration: appConfiguration)
    }
}

final class AccountContext {
    let sharedContext: SharedAccountContext
    let account: Account
    let window: Window
    
    var bindings: AccountContextBindings = AccountContextBindings()

    #if !SHARE
    let fetchManager: FetchManager
    let diceCache: DiceCache
    let inlinePacksContext: InlineStickersContext
    let cachedGroupCallContexts: AccountGroupCallContextCacheImpl
    private let skinTitlebar: SkinWindowTitlebar?
    lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: self.engine)
    let starsContext: StarsContext
    let tonContext: StarsContext
    private let walletContextStorage: Any?
    private let walletAvailabilityRefresh = MetaDisposable()
    private var isRefreshingWalletAvailability = false
    @available(macOS 10.15, *)
    var walletContext: WalletContext? {
        return walletContextStorage as? WalletContext
    }
    @available(macOS 10.15, *)
    func withWalletAvailability(_ completion: @escaping (Bool) -> Void) {
        guard !self.isRefreshingWalletAvailability else {
            return
        }
        if self.appConfiguration.isWalletAvailable {
            completion(true)
            return
        }
        self.isRefreshingWalletAvailability = true
        let refresh = self.engine.accountData.refreshedAppConfiguration()
        |> map(Optional.init)
        |> timeout(5.0, queue: .mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue
        self.walletAvailabilityRefresh.set(refresh.start(next: { [weak self] configuration in
            guard let self else { return }
            self.isRefreshingWalletAvailability = false
            completion((configuration ?? self.appConfiguration).isWalletAvailable)
        }))
    }

    lazy var giftAuctionsManager: GiftAuctionsManager = GiftAuctionsManager(account: self.account)
    lazy var loomStore: LoomStore = LoomStorePostbox.makeStore(postbox: self.account.postbox)
    lazy var loomAppData: LoomAppDataAccountBackend = self.makeLoomAppData()
    let starsSubscriptionsContext: StarsSubscriptionsContext
    let captureExclusionManager = CaptureExclusionManager()
    let currentCountriesConfiguration: Atomic<CountriesConfiguration> = Atomic(value: CountriesConfiguration(countries: []))
    let mediaContentSettings = ValuePromise<ContentSettingsConfiguration>(.default)
    var contentConfig: ContentSettingsConfiguration = .default {
        didSet { mediaContentSettings.set(contentConfig) }
    }

    private let _emojiGameInfo: Atomic<EmojiGameInfo> = Atomic(value: .unavailable)
    var emojiGameInfo: EmojiGameInfo {
        return _emojiGameInfo.with { $0 }
    }
    
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext {
        switch currency {
        case .stars:
            return starsContext
        case .ton:
            return tonContext
        }
    }

    #endif
    private(set) var timeDifference:TimeInterval  = 0
    #if !SHARE

    let peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager
    private let mainQueueContexts: AccountMainQueueContextsOwner
    var blockedPeersContext: BlockedPeersContext {
        return self.mainQueueContexts.value.blockedPeersContext
    }
    var storiesBlockedPeersContext: BlockedPeersContext {
        return self.mainQueueContexts.value.storiesBlockedPeersContext
    }
    var activeSessionsContext: ActiveSessionsContext {
        return self.mainQueueContexts.value.activeSessionsContext
    }
    var webSessions: WebSessionsContext {
        return self.mainQueueContexts.value.webSessions
    }
    let reactions: Reactions
    let dockControl: DockControl
    private(set) var reactionSettings: ReactionSettings = ReactionSettings.default
    private var chatInterfaceTempState:[PeerAndThreadId : ChatInterfaceTempState] = [:]

    private let _chatThemes: Promise<[(ChatTheme, TelegramPresentationTheme)]> = Promise([])
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> {
        return _chatThemes.get() |> deliverOnMainQueue
    }

    private let cloudThemes = AccountCloudThemes()
    var cloudThemeList: Signal<[TelegramTheme], NoError> {
        return cloudThemes.get()
    }

    private(set) var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) = ([], (0, 0))
    #endif

    private let _emoticonThemes = Atomic<[(ChatTheme, TelegramPresentationTheme)]>(value: [])
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] {
        return _emoticonThemes.with { $0 }
    }
    
    let cancelGlobalSearch:ValuePromise<Bool> = ValuePromise(ignoreRepeated: false)
    
    private(set) var isSupport: Bool = false
    private(set) var isExternal: Bool = false


    private(set) var isPremium: Bool = false
    #if !SHARE
    var premiumIsBlocked: Bool {
        return PremiumLimitConfig.isPurchaseBlocked(in: appConfiguration)
    }
    #endif
    
    let globalPeerHandler:Promise<ChatLocation?> = Promise()
    
    private let _globalLocationId = Atomic<ChatLocation?>(value: nil)
    var globalLocationId: ChatLocation? {
        return _globalLocationId.with { $0 }
    }
    
    let globalForumId:ValuePromise<PeerId?> = ValuePromise(nil, ignoreRepeated: true)
    
    func updateGlobalPeer() {
        _ = (self.globalPeerHandler.get() |> take(1)).start(next: { [weak self] location in
            self?.globalPeerHandler.set(.single(location))
        })
    }
    
    private(set) var autologinToken: String?

    private let _recentlyUserPeerIds = ValuePromise<[PeerId]>([])
    var recentlyUserPeerIds:Signal<[PeerId], NoError> {
        #if !SHARE
        return combineLatest(_recentlyUserPeerIds.get(), HiddenChatsContext.context(for: self.account).visibility) |> map { peerIds, visibility in
            return peerIds.filter { visibility.isVisible($0) }
        }
        #else
        return _recentlyUserPeerIds.get()
        #endif
    }

    var visibleRecentlyPeerUsed: [PeerId] {
        #if !SHARE
        let visibility = HiddenChatsContext.context(for: self.account).current
        return self.recentlyPeerUsed.filter { visibility.isVisible($0) }
        #else
        return self.recentlyPeerUsed
        #endif
    }
    
    private var recentlyPeerUsed: [PeerId] = [] {
        didSet { _recentlyUserPeerIds.set(recentlyPeerUsed) }
    }

    var peerId: PeerId {
        return account.peerId
    }
    
    private let actualizeCloudTheme = MetaDisposable()
    private let applyThemeDisposable = MetaDisposable()
    private let subscriptions = DisposableSet()
    private let _limitConfiguration: Atomic<LimitsConfiguration> = Atomic(value: LimitsConfiguration.defaultValue)

    private var _peerNameColors: PeerNameColors?
    
    var limitConfiguration: LimitsConfiguration {
        return _limitConfiguration.with { $0 }
    }
    
    private let _appConfiguration: Atomic<AppConfiguration> = Atomic(value: AppConfiguration.defaultValue)
    
    var appConfiguration: AppConfiguration {
        return _appConfiguration.with { $0 }
    }

    var meUrlPrefix: String {
        return appConfiguration.getStringValue("me_url_prefix", orElse: "https://t.me/")
    }

    var meUrlDisplayPrefix: String {
        let prefix = meUrlPrefix
        if let range = prefix.range(of: "://") {
            return String(prefix[range.upperBound...])
        }
        return prefix
    }

    var meUrlHost: String {
        var prefix = meUrlDisplayPrefix
        if prefix.hasSuffix("/") {
            prefix.removeLast()
        }
        return prefix
    }

    var peerNameColors: PeerNameColors {
        if let _peerNameColors = _peerNameColors {
            return _peerNameColors
        }
        return .init(colors: [:], darkColors: [:], displayOrder: [], profileColors: [:], profileDarkColors: [:], profilePaletteColors: [:], profilePaletteDarkColors: [:], profileStoryColors: [:], profileStoryDarkColors: [:], profileDisplayOrder: [], nameColorsChannelMinRequiredBoostLevel: [:], nameColorsGroupMinRequiredBoostLevel: [:])
    }

    private(set) var myPeer: Peer?

    static func applicationIsVisible() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let center = NotificationCenter.default
            let update: () -> Void = {
                let visible = !Platform.current.application.isHidden && NSApp.windows.contains(where: { window in
                    window.isVisible && !window.isMiniaturized
                })
                subscriber.putNext(visible)
            }
            let names: [Notification.Name] = [
                Platform.current.application.notification(.didHide),
                Platform.current.application.notification(.didUnhide),
                Platform.current.application.notification(.didBecomeActive),
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification
            ]
            let tokens = names.map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { _ in update() }
            }
            Queue.mainQueue().async(update)
            return ActionDisposable {
                for token in tokens {
                    center.removeObserver(token)
                }
            }
        } |> distinctUntilChanged
    }

    private let isKeyWindowValue: ValuePromise<Bool> = ValuePromise(ignoreRepeated: true)
    
    var isKeyWindow: Signal<Bool, NoError> {
        return isKeyWindowValue.get() |> deliverOnMainQueue
    }
    
    private let _autoplayMedia: Atomic<AutoplayMediaPreferences> = Atomic(value: AutoplayMediaPreferences.defaultSettings)
    
    var autoplayMedia: AutoplayMediaPreferences {
        return _autoplayMedia.with { $0 }
    }
    
    var layout:SplitViewState = .none {
        didSet {
            self.layoutHandler.set(self.layout)
        }
    }

    private let layoutHandler:ValuePromise<SplitViewState> = ValuePromise(ignoreRepeated:true)
    var layoutValue: Signal<SplitViewState, NoError> {
        return layoutHandler.get()
    }

    var isInGlobalSearch: Bool = false

    private let _contentSettings: Atomic<ContentSettings> = Atomic(value: ContentSettings.default)
    
    var contentSettings: ContentSettings {
        return _contentSettings.with { $0 }
    }
    
    private let _stickerSettings: Atomic<StickerSettings> = Atomic(value: StickerSettings.defaultSettings)
    
    var stickerSettings: StickerSettings {
        return _stickerSettings.with { $0 }
    }
    
    let engine: TelegramEngine

    private(set) var audioTranscriptionTrial: AudioTranscription.TrialState = .defaultValue

    init(sharedContext: SharedAccountContext, window: Window, account: Account, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil) {
        self.sharedContext = sharedContext
        self.account = account
        self.window = window
        self.engine = TelegramEngine(account: account)
        self.engine.feed.resumeEventReporting()
        self.isSupport = isSupport
        self.isExternal = isExternal
        var walletAvailability: ValuePromise<Bool>?
        #if !SHARE
        self.mainQueueContexts = AccountMainQueueContextsOwner(AccountMainQueueContexts(account: account, engine: self.engine))
        self.peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(self.engine, account: account)
        self.diceCache = DiceCache(postbox: account.postbox, engine: self.engine)
        self.inlinePacksContext = .init(postbox: account.postbox, engine: self.engine)
        self.fetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: DownloadedMediaStoreManagerImpl(postbox: account.postbox, accountManager: sharedContext.accountManager))
        self.cachedGroupCallContexts = AccountGroupCallContextCacheImpl()
        self.skinTitlebar = isExternal ? nil : SkinWindowTitlebar(window: window, unreadCount: accountBadgeCount(account, sharedContext: sharedContext))
        self.reactions = Reactions(engine)
        self.dockControl = DockControl(engine, accountManager: sharedContext.accountManager)
        self.starsContext = engine.payments.peerStarsContext()
        self.tonContext = engine.payments.peerTonContext()
        self.starsSubscriptionsContext = engine.payments.peerStarsSubscriptionsContext(starsContext: self.starsContext)

        if #available(macOS 10.15, *), !isSupport && !isExternal {
            let accountIsCurrent = sharedContext.activeAccounts
            |> map { primary, _, _ in
                return primary?.id == account.id
            }
            |> distinctUntilChanged
            let availability = ValuePromise<Bool>(ignoreRepeated: true)
            walletAvailability = availability
            let networkAvailable = combineLatest(account.networkState, availability.get())
            |> map { state, walletAvailable -> Bool in
                guard walletAvailable else {
                    return false
                }
                if case .waitingForNetwork = state {
                    return false
                } else {
                    return true
                }
            }
            |> distinctUntilChanged
            let environment = account.testingEnvironment ? "test" : "production"
            self.walletContextStorage = WalletContext(
                engine: self.engine,
                storageNamespace: "telegram.\(environment).\(UInt64(bitPattern: account.peerId.toInt64()))",
                applicationInForeground: AccountContext.applicationIsVisible(),
                accountIsCurrent: accountIsCurrent,
                networkAvailable: networkAvailable,
                applicationIsPasscodeLocked: (Platform.current.application.delegate as? AppDelegate)?.isPasscodeLocked ?? .single(false),
                log: { message in
                    Logger.shared.log("WalletContext", message)
                    #if DEBUG
                    print("[Wallet] \(message)")
                    #endif
                }
            )
        } else {
            self.walletContextStorage = nil
        }
        if #available(macOS 10.15, *), let walletContext = self.walletContext {
            walletContext.setAuthorizationPresenter { [weak self] request in
                return try await requestWalletPasscodeAuthorization(context: self, request: request)
            }
        }

        self.reactions.checkStarsAmount = { [weak self] amount, peerId in
            if let self {
                let starsAllowed = self.engine.data.get(TelegramEngine.EngineData.Item.Peer.ReactionSettings(id: peerId)) |> map { $0.knownValue?.starsAllowed == true }
                
                return combineLatest(queue: .mainQueue(), self.starsContext.state
                                     |> filter { $0 != nil }
                                     |> map { $0! }
                                     |> take(1)
                                     |> map { state in
                                        return state.balance.value >= amount
                                     }, starsAllowed)
            } else {
                return .single((false, false))
            }
        }
        
        self.reactions.failStarsAmount = { [weak self] amount, messageId in
            if let self {
                let signal = self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue
                _ = signal.start(next: { [weak self] peer in
                    if let peer = peer, let self {
                        self.presentStarsTopup(peer: peer, amount: Int64(amount))
                    }
                })
            }
        }
        
        self.reactions.successStarsAmount = { [weak self] amount in
            self?.starsContext.add(balance: amount)
        }
        self.reactions.starsDisabled = { [weak self] in
            self?.presentStarsDisabledAlert()
        }
        
        let products: Signal<[InAppPurchaseManager.Product], NoError>
        #if APP_STORE
        products = inAppPurchaseManager.availableProducts |> map {
            $0
        }
        #else
        products = .single([])
        #endif
        
        let signal = combineLatest(
            engine.payments.premiumGiftCodeOptions(peerId: nil),
            products
        )
        |> map { options, products in
            var gifts: [PremiumGiftProduct] = []
            for option in options {
                let product = products.first(where: { $0.id == option.storeProductId })
                gifts.append(PremiumGiftProduct(giftOption: option, storeProduct: product))
            }
            let defaultPrice: (Int64, NSDecimalNumber)
            if let defaultProduct = products.first(where: { $0.id == "org.telegram.telegramPremium.monthly" }) {
                defaultPrice = (defaultProduct.priceCurrencyAndAmount.amount, defaultProduct.priceValue)
            } else if let defaultProduct = options.first(where: { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" }) {
                defaultPrice = (defaultProduct.amount / Int64(defaultProduct.months), NSDecimalNumber(value: 1))
            } else {
                defaultPrice = (1, NSDecimalNumber(value: 1))
            }
            return (gifts, defaultPrice)
        } |> deliverOnMainQueue
        
        subscriptions.add(signal.start(next: { [weak self] value in
            self?.premiumProductsAndPrice = value
        }))

    #endif
        
        let engine = self.engine
        
        repliesPeerId = account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        
        if let initialData {
            self.isPremium = initialData.isPremium
            if let configuration = initialData.appConfiguration.value {
                _ = self._appConfiguration.swap(configuration)
            }
        }

        let limitConfiguration = _limitConfiguration
        subscriptions.add(account.postbox.preferencesView(keys: [PreferencesKeys.limitsConfiguration]).start(next: { view in
            _ = limitConfiguration.swap(view.values[PreferencesKeys.limitsConfiguration]?.get(LimitsConfiguration.self) ?? LimitsConfiguration.defaultValue)
        }))
        let appConfiguration = _appConfiguration
        let contentSettings = _contentSettings
        let entries = account.postbox.preferencesView(keys: [PreferencesKeys.appConfiguration])
        |> map { $0.values[PreferencesKeys.appConfiguration] }
        subscriptions.add(LaunchAppConfiguration.observe(entries, initial: initialData?.appConfiguration, walletAvailability: walletAvailability, updateConfiguration: { configuration in
            _ = appConfiguration.swap(configuration)
            #if !SHARE
            let flag = configuration.data?["macos_accessibility_disabled"]
            let disabled = (flag as? Bool) ?? ((flag as? Double).map { $0 != 0 } ?? false)
            DispatchQueue.main.async {
                if FastSettings.accessibilityServerDisabled != disabled {
                    FastSettings.accessibilityServerDisabled = disabled
                }
                Platform.accessibilityTreeEnabled = FastSettings.accessibilityTreeEffective
            }
            #endif
        }, updateContentSettings: { settings in
            _ = contentSettings.swap(settings)
        }))
        #if !SHARE
        let emojiGameInfo = _emojiGameInfo
        subscriptions.add(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame()).start(next: { info in
            _ = emojiGameInfo.swap(info)
        }))
        #endif
 
        let accountPeer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        subscriptions.add(observeAccountPeer(accountPeer, trial: {
            engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.AudioTranscriptionTrial())
        }, updatePeer: { [weak self] peer, premium in
            self?.myPeer = peer
            self?.isPremium = premium
        }, updateTrial: { [weak self] state in
            self?.audioTranscriptionTrial = state
        }))

        #if !SHARE
       
        let chatThemes = preparedChatThemes(presentation: themeSignal, themes: engine.themes.getChatThemes(accountManager: sharedContext.accountManager), cacheWallpaper: { wallpaper in
            moveWallpaperToCache(postbox: account.postbox, wallpaper: wallpaper)
        })
        let themes = (chatThemes |> then(.complete() |> suspendAwareDelay(20.0 * 60.0, queue: .concurrentDefaultQueue()))) |> restart
        
        subscriptions.add(themes.start(next: { [weak self] values in
            _ = self?._emoticonThemes.swap(values)
            self?._chatThemes.set(.single(values))
        }))
        
        cloudThemes.observe(engine.themes.themes(accountManager: sharedContext.accountManager))

        let settings = account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings])
           |> map { preferencesView -> ReactionSettings in
               let reactionSettings: ReactionSettings
               if let entry = preferencesView.values[PreferencesKeys.reactionSettings], let value = entry.get(ReactionSettings.self) {
                   reactionSettings = value
               } else {
                   reactionSettings = .default
               }
               return reactionSettings
           } |> deliverOnMainQueue
        
        subscriptions.add(settings.start(next: { [weak self] settings in
            self?.reactionSettings = settings
        }))
        
        #endif
        
        subscriptions.add(combineLatest(queue: .mainQueue(), engine.accountData.observeAvailableColorOptions(scope: .profile), engine.accountData.observeAvailableColorOptions(scope: .replies)).start(next: { [weak self] profile, replies in
            self?._peerNameColors = .with(availableReplyColors: replies, availableProfileColors: profile)
        }))
        
        let autoplayMedia = _autoplayMedia
        subscriptions.add(account.postbox.preferencesView(keys: [ApplicationSpecificPreferencesKeys.autoplayMedia]).start(next: { view in
            _ = autoplayMedia.swap(view.values[ApplicationSpecificPreferencesKeys.autoplayMedia]?.get(AutoplayMediaPreferences.self) ?? AutoplayMediaPreferences.defaultSettings)
        }))
        
        #if !SHARE
        if !isExternal {
            subscriptions.add(CacheStorageEnforcement.enforce(mediaBox: account.postbox.mediaBox, accountManager: sharedContext.accountManager))
        }
        #endif

        let st = _stickerSettings
        subscriptions.add(InAppSettings.stickerSettings(postbox: account.postbox).start(next: { settings in
            _ = st.swap(settings)
        }))

        globalPeerHandler.set(.single(nil))
        
        let ticks = Signal<Void, NoError>.single(()) |> delay(5, queue: .mainQueue()) |> restart
        subscriptions.add((Signal<Void, NoError>.single(()) |> then(ticks)).start(next: { [weak self, weak account] in
            guard let time = account?.network.globalTime, time > 0 else { return }
            self?.timeDifference = floor(time - Date().timeIntervalSince1970)
        }))

        let passthrough: Atomic<Bool> = Atomic(value: false)
        let cloudSignal = appearanceSignal |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
            return lhs.presentation.cloudTheme == rhs.presentation.cloudTheme
        }) |> take(until: { _ in
            return .init(passthrough: passthrough.swap(true), complete: false)
        })
        |> deliverOnMainQueue
        subscriptions.add(cloudSignal.start(next: { [weak self] value in
            self?.updateTheme(value.presentation.cloudTheme, palette: value.presentation.colors)
        }))

        var previousCount: Int?
        subscriptions.add(engine.peers.updatedChatListFilters().start(next: { filters in
            defer { previousCount = filters.count }
            guard let previousCount, filters.count > previousCount, filters.count > 3 else { return }
            _ = updateChatListFolderSettings(account.postbox, {
                $0.interacted ? $0 : $0.withUpdatedSidebar(true)
            }).start()
        }))

        NotificationCenter.default.addObserver(self, selector: #selector(updateKeyWindow), name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(updateKeyWindow), name: NSWindow.didResignKeyNotification, object: window)

        #if !SHARE
        let freeSpace: Signal<UInt64?, NoError> = deferred { .single(freeSystemGigabytes()) } |> runOn(.concurrentDefaultQueue())
        let freeSpaceSignal = (freeSpace |> then(.complete() |> suspendAwareDelay(60 * 30, queue: .concurrentDefaultQueue()))) |> restart
        let isLocked = (Platform.current.application.delegate as? AppDelegate)?.passlock ?? .single(false)
        subscriptions.add(combineLatest(queue: .mainQueue(), freeSpaceSignal, isKeyWindow, isLocked).start(next: { [weak self] space, isKeyWindow, locked in
            guard let self, !self.isExternal, isKeyWindow, !locked, let space, space < 5 else { return }
            let now = Date().timeIntervalSince1970
            if let lastTimeFreeSpaceNotified, lastTimeFreeSpaceNotified + 60 * 60 * 3 >= now { return }
            lastTimeFreeSpaceNotified = now
            self.presentOutOfMemoryWarning(freeSpace: space)
        }))

        account.callSessionManager.updateVersions(versions: OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { version, supportsVideo -> CallSessionManagerImplementationVersion in
            CallSessionManagerImplementationVersion(version: version, supportsVideo: supportsVideo)
        })

        #endif
        
        self.subscriptions.add(globalPeerHandler.get().start(next: { [weak self] value in
            _ = self?._globalLocationId.swap(value)
        }))
        let autologinToken = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.Links()) |> deliverOnMainQueue
        
        subscriptions.add(autologinToken.start(next: { [weak self] token in
            self?.autologinToken = token.autologinToken
        }))

        #if !SHARE
        let countries = self.currentCountriesConfiguration
        DispatchQueue.global(qos: .userInitiated).async {
            let bundled = CountriesConfiguration(countries: loadCountryCodes())
            _ = countries.modify { $0.countries.isEmpty ? bundled : $0 }
        }

        subscriptions.add((Signal<Void, NoError>.single(())
        |> delay(2.0, queue: .mainQueue())).startStandalone(next: { [weak self] _ in
            self?.deferredStartup()
        }))
        #endif
    }

    #if !SHARE
    private func deferredStartup() {
        _ = engine.payments.keepStarGiftsUpdated().start()
        _ = engine.peers.requestGlobalRecommendedChannelsIfNeeded().startStandalone()
        _ = engine.peers.requestRecommendedAppsIfNeeded().startStandalone()
        subscriptions.add(engine.peers.managedUpdatedRecentApps().startStandalone())

        let currentCountriesConfiguration = self.currentCountriesConfiguration
        subscriptions.add((engine.localization.getCountriesList(accountManager: sharedContext.accountManager, langCode: nil)
        |> deliverOnMainQueue).start(next: { value in
            let _ = currentCountriesConfiguration.swap(CountriesConfiguration(countries: value))
        }))

        subscriptions.add((contentSettingsConfiguration(network: account.network) |> deliverOnMainQueue).startStandalone(next: { [weak self] settings in
            self?.contentConfig = settings
        }))

        subscriptions.add(requestApplicationIcons(engine: engine).start())
        loomUpdatesAccountReady()
        subscriptions.add(HTMLWidgetStorage.shared.pruneDeletedMessages(postbox: account.postbox, basePath: account.basePath))
    }
    #endif

    @objc private func updateKeyWindow() {
        self.isKeyWindowValue.set(window.isKeyWindow)
    }
    
    func focus() {
        window.makeKeyAndOrderFront(nil)
    }
    
    func isLite(_ key: LiteModeKey = .any) -> Bool {
        #if !SHARE
        return sharedContext.isLite(key)
        #else
        return false
        #endif
    }
    
    private func updateTheme(_ cloudTheme: TelegramTheme?, palette: ColorPalette) {
        if let cloudTheme {
            _ = applyTheme(accountManager: self.sharedContext.accountManager, account: self.account, theme: cloudTheme).start()
            let signal = actualizedTheme(account: self.account, accountManager: self.sharedContext.accountManager, theme: cloudTheme) |> deliverOnMainQueue
            self.actualizeCloudTheme.set(signal.start(next: { [weak self] cloudTheme in
                if let `self` = self {
                    self.applyThemeDisposable.set(downloadAndApplyCloudTheme(context: self, theme: cloudTheme, install: theme.cloudTheme?.id != cloudTheme.id).start())
                }
            }))
        } else {
            actualizeCloudTheme.set(applyTheme(accountManager: self.sharedContext.accountManager, account: self.account, theme: nil).start())
            applyThemeDisposable.set(updateThemeInteractivetly(accountManager: self.sharedContext.accountManager, f: {
                return $0.withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
            }).start())
        }
    }
    
    var timestamp: Int32 {
        var time:TimeInterval = TimeInterval(Date().timeIntervalSince1970)
        time += self.timeDifference
        guard time.isFinite, time > Double(Int32.min), time < Double(Int32.max) else {
            return Int32(clamping: Int64(Date().timeIntervalSince1970))
        }
        return Int32(time)
    }

    #if !SHARE
    func setChatInterfaceTempState(_ state: ChatInterfaceTempState, for peerId: PeerId, threadId: Int64?) {
        chatInterfaceTempState[PeerAndThreadId(peerId: peerId, threadId: threadId)] = state.editState == nil ? nil : state
    }

    func getChatInterfaceTempState(_ peerId: PeerId?, threadId: Int64?) -> ChatInterfaceTempState? {
        peerId.flatMap { chatInterfaceTempState[PeerAndThreadId(peerId: $0, threadId: threadId)] }
    }

    var premiumLimits: PremiumLimitConfig {
        return PremiumLimitConfig(appConfiguration: appConfiguration)
    }
    var premiumOrder:PremiumPromoOrder {
        return PremiumPromoOrder(appConfiguration: appConfiguration)
    }
    #endif
    
    var debug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    deinit {
       cleanup()
       #if !SHARE
       self.mainQueueContexts.releaseOnMainQueue()
       #endif
    }

    func cleanup() {
        actualizeCloudTheme.dispose()
        applyThemeDisposable.dispose()
        subscriptions.dispose()
        NotificationCenter.default.removeObserver(self)
        #if !SHARE
        self.walletAvailabilityRefresh.dispose()
        self.skinTitlebar?.cleanup()
        self.diceCache.cleanup()
        _chatThemes.set(.single([]))
        cloudThemes.clear()
        dockControl.clear()
        captureExclusionManager.cleanup()
        #endif
    }
    
    var isFrozen: Bool {
        return appConfiguration.getGeneralValue("freeze_since_date", orElse: 0) != 0
    }

    func addRecentlyUsedPeer(peerId: PeerId) {
        var recent = recentlyPeerUsed
        if let index = recent.firstIndex(of: peerId) { recent.remove(at: index) }
        recent.insert(peerId, at: 0)
        recentlyPeerUsed = recent
    }

    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput {
        switch location {
        case let .peer(peerId):
            return .peer(peerId: peerId, threadId: nil)
        case let .thread(data):
            if data.isForumPost || data.peerId.namespace != Namespaces.Peer.CloudChannel || data.isMonoforumPost {
                return .peer(peerId: data.peerId, threadId: data.threadId)
            } else {
                let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
                return .thread(peerId: data.peerId, threadId: data.threadId, data: context.state)
            }
        }
    }
    
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> {
        guard case let .thread(data) = location else { return .single(nil) }
        if data.isForumPost {
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId))
            |> map { info in info.map { MessageId(peerId: data.peerId, namespace: Namespaces.Message.Cloud, id: $0.maxOutgoingReadId) } }
        }
        guard data.peerId.namespace == Namespaces.Peer.CloudChannel else { return .single(nil) }
        return chatLocationContext(holder: contextHolder, account: account, data: data).maxReadOutgoingMessageId
    }

    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> {
        switch location {
        case let .peer(peerId):
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId, handleThreads: false))
        case let .thread(data):
            if data.isForumPost {
                return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId))
                |> map { Int($0?.incomingUnreadCount ?? 0) }
            }
            guard data.peerId.namespace == Namespaces.Peer.CloudChannel else { return .single(0) }
            return chatLocationContext(holder: contextHolder, account: account, data: data).unreadCount
        }
    }

    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {
        #if !SHARE
        UNUserNotifications.current?.clearNotifies(location.peerId, maxId: messageIndex.id, accountId: account.id)
        #endif
        switch location {
        case .peer:
            let _ = self.engine.messages.applyMaxReadIndexInteractively(index: messageIndex).start()
        case let .thread(data):
            let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
            context.applyMaxReadIndex(messageIndex: messageIndex)
        }
    }
}

func downloadAndApplyCloudTheme(context: AccountContext, theme cloudTheme: TelegramTheme, palette: ColorPalette? = nil, install: Bool = false) -> Signal<Never, Void> {
    let cloudSettings = cloudTheme.effectiveSettings(for: palette ?? theme.colors)
    guard cloudSettings != nil || cloudTheme.file != nil else { return .complete() }
    return Signal { subscriber in
        let disposables = DisposableSet()
        func apply(_ palette: ColorPalette, associated: AssociatedWallpaper? = nil, cached: Wallpaper? = nil) {
            _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
                var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(cloudTheme)
                let updated = (palette.isDark ? settings.defaultDark : settings.defaultDay).updateCloud { current in
                    let wallpaper = associated ?? current?.wallpaper ?? AssociatedWallpaper(cloud: nil, wallpaper: palette.wallpaper.wallpaper)
                    return DefaultCloudTheme(cloud: cloudTheme, palette: palette, wallpaper: wallpaper)
                }
                settings = palette.isDark ? settings.withUpdatedDefaultDark(updated) : settings.withUpdatedDefaultDay(updated)
                if let associated {
                    let active = cached.map { AssociatedWallpaper(cloud: associated.cloud, wallpaper: $0) } ?? associated
                    settings = settings.withUpdatedDefaultIsDark(palette.isDark).updateWallpaper {
                        $0.withUpdatedWallpaper(active.wallpaper).withUpdatedAssociated(active)
                    }.saveDefaultWallpaper()
                }
                #if !SHARE
                if let cloudSettings {
                    settings = settings.withSavedAssociatedTheme().saveDefaultAccent(color: cloudSettings.accent)
                }
                #endif
                return settings
            }).start()
            subscriber.putCompletion()
        }

        #if !SHARE
        func cache(_ cloud: TelegramWallpaper, palette: ColorPalette, settings: WallpaperSettings? = nil) {
            let wallpaper = settings.map { Wallpaper(cloud).withUpdatedSettings($0) } ?? Wallpaper(cloud)
            disposables.add(moveWallpaperToCache(postbox: context.account.postbox, wallpaper: wallpaper).start(next: { cached in
                let associated = AssociatedWallpaper(cloud: cloud, wallpaper: cloudSettings == nil ? wallpaper : cached)
                apply(palette, associated: associated, cached: cached)
            }))
        }

        func shouldReplaceWallpaper() -> Bool {
            install || theme.wallpaper.wallpaper == theme.wallpaper.associated?.wallpaper
        }
        #endif

        if let cloudSettings {
            #if !SHARE
            let palette = cloudSettings.palette
            if let wallpaper = cloudSettings.wallpaper, shouldReplaceWallpaper() {
                cache(wallpaper, palette: palette)
            } else if install, let wallpaper = palette.wallpaper.wallpaper.cloudWallpaper {
                cache(wallpaper, palette: palette)
            } else {
                apply(palette)
            }
            #endif
        } else if let file = cloudTheme.file {
            let mediaBox = context.account.postbox.mediaBox
            disposables.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .file, reference: .standalone(resource: file.resource)).start())
            let resource = mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)
            disposables.add(resource.start(next: { data in
                guard let palette = data.read().flatMap({ String(data: $0, encoding: .utf8) }).flatMap({ importPalette(contents: $0) }) else { return }
                #if !SHARE
                guard shouldReplaceWallpaper() else { return apply(palette) }
                switch palette.wallpaper {
                case .none:
                    apply(palette, associated: AssociatedWallpaper(cloud: nil, wallpaper: .none))
                case .builtin:
                    cache(.builtin(WallpaperSettings()), palette: palette, settings: WallpaperSettings())
                case let .color(color):
                    cache(.color(color.argb), palette: palette, settings: WallpaperSettings())
                case let .url(string):
                    guard case let .wallpaper(_, _, preview) = inApp(for: string as NSString, context: context) else { return apply(palette) }
                    switch preview {
                    case let .slug(slug, settings):
                        if let cloud = theme.wallpaper.associated?.cloud, case let .file(values) = cloud, values.settings == settings {
                            cache(cloud, palette: palette, settings: settings)
                        } else {
                            disposables.add(getWallpaper(network: context.account.network, slug: slug).start(next: {
                                cache($0, palette: palette, settings: settings)
                            }, error: { _ in subscriber.putCompletion() }))
                        }
                    case let .gradient(_, colors, settings):
                        let values = colors.map { $0.rgb }
                        let gradient = WallpaperSettings(colors: values, rotation: settings.rotation)
                        cache(.gradient(.init(id: nil, colors: values, settings: gradient)), palette: palette, settings: gradient)
                    default:
                        apply(palette)
                    }
                }
                #else
                apply(palette)
                #endif
            }))
        }
        return disposables
    }
    |> runOn(.mainQueue())
    |> deliverOnMainQueue
}

extension ReplyThreadHistoryContext: @retroactive ChatLocationContextHolder {}

private func chatLocationContext(holder: Atomic<ChatLocationContextHolder?>, account: Account, data: ChatReplyThreadMessage) -> ReplyThreadHistoryContext {
    holder.modify { current in
        current as? ReplyThreadHistoryContext ?? ReplyThreadHistoryContext(account: account, peerId: data.peerId, data: data)
    } as! ReplyThreadHistoryContext
}

#if !SHARE
extension AccountContext: ChatThemesContextProviding {}
extension AccountContext: CaptureExclusionContextProviding {}
extension AccountContext: FetchManagerContextProviding {}
extension AccountContext: ReactionsContextProviding {}
extension AccountContext: DiceCacheContextProviding {}
extension AccountContext: InlineStickersContextProviding {}
#endif
