import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import Colors; import FoundationUtils; import LoomUI; import PlatformServices
import ThemeSettings
#if !SHARE
import FeatureScreensUI
import InputDataUI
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

final class AccountContext: AccountContextCore<SharedAccountContext> {
    #if !SHARE
    let fetchManager: FetchManager
    let diceCache: DiceCache
    let inlinePacksContext: InlineStickersContext
    let cachedGroupCallContexts: AccountGroupCallContextCacheImpl
    private let skinTitlebar: SkinWindowTitlebar?
    lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: self.engine)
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

    lazy var loomStore: LoomStore = LoomStorePostbox.makeStore(postbox: self.account.postbox)
    lazy var loomAppData: LoomAppDataAccountBackend = self.makeLoomAppData()
    let captureExclusionManager = CaptureExclusionManager()
    let currentCountriesConfiguration: Atomic<CountriesConfiguration> = Atomic(value: CountriesConfiguration(countries: []))
    let reactions: Reactions
    let dockControl: DockControl
    private var chatInterfaceTempState:[PeerAndThreadId : ChatInterfaceTempState] = [:]

    private let _chatThemes: Promise<[(ChatTheme, TelegramPresentationTheme)]> = Promise([])
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> {
        return _chatThemes.get() |> deliverOnMainQueue
    }

    #endif

    private let _emoticonThemes = Atomic<[(ChatTheme, TelegramPresentationTheme)]>(value: [])
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] {
        return _emoticonThemes.with { $0 }
    }
    
    #if !SHARE
    override var recentlyUserPeerIds: Signal<[PeerId], NoError> {
        combineLatest(super.recentlyUserPeerIds, HiddenChatsContext.context(for: account).visibility) |> map { peerIds, visibility in peerIds.filter { visibility.isVisible($0) } }
    }

    var visibleRecentlyPeerUsed: [PeerId] {
        let visibility = HiddenChatsContext.context(for: account).current
        return recentlyPeerUsed.filter { visibility.isVisible($0) }
    }
    #endif

    private let actualizeCloudTheme = MetaDisposable()
    private let applyThemeDisposable = MetaDisposable()

    static func applicationIsVisible() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let center = NotificationCenter.default
            let update: () -> Void = {
                let visible = !Platform.current.application.isHidden && Platform.current.application.openWindows.contains {
                    let state = Platform.current.application.windowState($0)
                    return state.isOrderedIn && !state.isMinimized
                }
                subscriber.putNext(visible)
            }
            let events: [PlatformApplicationEvent] = [.didHide, .didUnhide, .didBecomeActive, .windowDidMiniaturize, .windowDidDeminiaturize]
            let tokens = events.map { event in
                center.addObserver(forName: Platform.current.application.notification(event), object: nil, queue: .main) { _ in update() }
            }
            Queue.mainQueue().async(update)
            return ActionDisposable {
                for token in tokens {
                    center.removeObserver(token)
                }
            }
        } |> distinctUntilChanged
    }

    init(sharedContext: SharedAccountContext, window: PlatformWindow, account: Account, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil) {
        let engine = TelegramEngine(account: account)
        var walletAvailability: ValuePromise<Bool>?
        #if !SHARE
        self.diceCache = DiceCache(postbox: account.postbox, engine: engine)
        self.inlinePacksContext = .init(postbox: account.postbox, engine: engine)
        self.fetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: DownloadedMediaStoreManagerImpl(postbox: account.postbox, accountManager: sharedContext.accountManager))
        self.cachedGroupCallContexts = AccountGroupCallContextCacheImpl()
        self.skinTitlebar = isExternal ? nil : SkinWindowTitlebar(window: window, unreadCount: accountBadgeCount(account, sharedContext: sharedContext))
        self.reactions = Reactions(engine)
        self.dockControl = DockControl(engine, accountManager: sharedContext.accountManager)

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
                engine: engine,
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
        #endif

        repliesPeerId = account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        super.init(engine: engine, sharedContext: sharedContext, window: window, isSupport: isSupport, isExternal: isExternal, initialData: initialData, walletAvailability: walletAvailability, configurationChanged: { configuration in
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
        })

        #if !SHARE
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
        
        #if APP_STORE
        observePremiumProducts(inAppPurchaseManager.availableProducts)
        #else
        observePremiumProducts(.single([]))
        #endif

        let chatThemes = preparedChatThemes(presentation: themeSignal, themes: engine.themes.getChatThemes(accountManager: sharedContext.accountManager), cacheWallpaper: { wallpaper in
            moveWallpaperToCache(postbox: account.postbox, wallpaper: wallpaper)
        })
        let themes = (chatThemes |> then(.complete() |> suspendAwareDelay(20.0 * 60.0, queue: .concurrentDefaultQueue()))) |> restart
        
        subscriptions.add(themes.start(next: { [weak self] values in
            _ = self?._emoticonThemes.swap(values)
            self?._chatThemes.set(.single(values))
        }))
        
        #endif

        #if !SHARE
        if !isExternal {
            subscriptions.add(CacheStorageEnforcement.enforce(mediaBox: account.postbox.mediaBox, accountManager: sharedContext.accountManager))
        }
        #endif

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

    func focus() {
        #if !SHARE
        window.makeKeyAndOrderFront(nil)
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
    
    #if !SHARE
    func setChatInterfaceTempState(_ state: ChatInterfaceTempState, for peerId: PeerId, threadId: Int64?) {
        chatInterfaceTempState[PeerAndThreadId(peerId: peerId, threadId: threadId)] = state.editState == nil ? nil : state
    }

    func getChatInterfaceTempState(_ peerId: PeerId?, threadId: Int64?) -> ChatInterfaceTempState? {
        peerId.flatMap { chatInterfaceTempState[PeerAndThreadId(peerId: $0, threadId: threadId)] }
    }

    #endif

    var debug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    deinit { cleanupMac() }

    override func cleanup() {
        cleanupMac()
        super.cleanup()
    }

    private func cleanupMac() {
        actualizeCloudTheme.dispose()
        applyThemeDisposable.dispose()
        #if !SHARE
        walletAvailabilityRefresh.dispose()
        skinTitlebar?.cleanup()
        diceCache.cleanup()
        _chatThemes.set(.single([]))
        dockControl.clear()
        captureExclusionManager.cleanup()
        #endif
    }

    #if !SHARE
    override func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {
        DeliveredNotifications.clear(location.peerId, maxId: messageIndex.id, accountId: account.id)
        super.applyMaxReadIndex(for: location, contextHolder: contextHolder, messageIndex: messageIndex)
    }
    #endif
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
                        let values = colors.map { $0 & 0xffffff }
                        let gradient = WallpaperSettings(colors: values, rotation: settings.rotation)
                        cache(.gradient(.init(id: nil, colors: values, settings: gradient)), palette: palette, settings: gradient)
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

#if !SHARE
extension AccountContext: ChatThemesContextProviding {}
extension AccountContext: CaptureExclusionContextProviding {}
extension AccountContext: FetchManagerContextProviding {}
extension AccountContext: ReactionsContextProviding {}
extension AccountContext: DiceCacheContextProviding {}
extension AccountContext: InlineStickersContextProviding {}
#endif
