import AppAnalytics
import CaptureExclusion
import ChatHistoryModel
import ChatMessageContent
import ChatModeTypes
import DataUsageUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InAppSettings
import FoundationUtils
import GalleryUI
import HiddenChats
import HTMLBubbles
import InlineStickers
import InputDataUI
import LoomStore
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils

private var freeSpaceNoticeTime: TimeInterval?

private final class ServerNotice {
    private var isShown = true
    init() { Analytics.shared.screens.showStandalone(.appServerNotice, owner: self) }
    func end() {
        if isShown { Analytics.shared.screens.hideStandalone(owner: self) }
        isShown = false
    }
    deinit { end() }
}

open class AppContext<Shared: AppShared & SharedAccountContextProtocol>: AccountContextCore<Shared>, CaptureExclusionContextProviding, ChatThemesContextProviding, DiceCacheContextProviding, FetchManagerContextProviding, InlineStickersContextProviding, ReactionsContextProviding {
    public let captureExclusionManager = CaptureExclusionManager()
    public let diceCache: DiceCache
    public let dockControl: DockControl
    public let fetchManager: FetchManager
    public let inlinePacksContext: InlineStickersContext
    public let reactions: Reactions
    public private(set) lazy var loomStore = LoomStorePostbox.makeStore(itemCache: engine.itemCache)
    public private(set) lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: engine)

    private let chatThemesValue = Promise<[(ChatTheme, TelegramPresentationTheme)]>([])
    private let emoticonThemesValue = Atomic<[(ChatTheme, TelegramPresentationTheme)]>(value: [])
    public var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { chatThemesValue.get() |> deliverOnMainQueue }
    public var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { emoticonThemesValue.with { $0 } }

    private var hiddenChats: HiddenChatsContext { HiddenChatsContext.context(for: account) }
    override open var recentlyUserPeerIds: Signal<[EnginePeer.Id], NoError> {
        combineLatest(super.recentlyUserPeerIds, hiddenChats.visibility) |> map { peerIds, visibility in peerIds.filter { visibility.isVisible($0) } }
    }

    override public init(engine: TelegramEngine, sharedContext: Shared, window: PlatformWindow, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil,
                         walletAvailability: ValuePromise<Bool>? = nil, configurationChanged: @escaping (AppConfiguration) -> Void = { _ in }) {
        DesktopSettingsBackend.open(engine)
        let postbox = engine.account.postbox
        diceCache = DiceCache(postbox: postbox, engine: engine)
        dockControl = DockControl(engine, accountManager: sharedContext.accountManager)
        inlinePacksContext = InlineStickersContext(engine: engine)
        fetchManager = FetchManagerImpl(engine: engine, storeManager: DownloadedMediaStoreManagerImpl(engine: engine))
        reactions = Reactions(engine)
        repliesPeerId = engine.account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        super.init(engine: engine, sharedContext: sharedContext, window: window, isSupport: isSupport, isExternal: isExternal, initialData: initialData, walletAvailability: walletAvailability, configurationChanged: configurationChanged)
        account.callSessionManager.updateVersions(versions: .supported)
        connectReactions()
        observeChatThemes()
        if let context = self as? any AppAccountContext { subscriptions.add(followCloudTheme(context)) }
        if !isExternal {
            subscriptions.add(CacheStorageEnforcement.enforce(folder: postbox.mediaBox.basePath, accountManager: sharedContext.accountManager) { [weak files = postbox.mediaBox] in files?.setMaxStoreTimes(general: $0.general, shortLived: $0.shortLived, gigabytesLimit: $0.gigabytes) })
            observeFreeSpace()
            subscriptions.add((postbox.timestampBasedMessageAttributesView(tag: 1) |> mapToSignal { _ in engine.resources.removeExpiredMedia() } |> delay(2.0, queue: .mainQueue())).start())
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let bundled = CountriesConfiguration(countries: loadCountryCodes())
            _ = currentCountries.modify { $0.countries.isEmpty ? bundled : $0 }
        }
        subscriptions.add((Signal<Void, NoError>.single(()) |> delay(2.0, queue: .mainQueue())).startStandalone(next: { [weak self] in self?.deferredStartup() }))
    }

    private func connectReactions() {
        reactions.checkStarsAmount = { [weak self] amount, peerId in
            guard let self else { return .single((false, false)) }
            let allowed = engine.data.get(TelegramEngine.EngineData.Item.Peer.ReactionSettings(id: peerId)) |> map { $0.knownValue?.starsAllowed == true }
            return combineLatest(queue: .mainQueue(), starsContext.state |> filter { $0 != nil } |> take(1) |> map { $0!.balance.value >= amount }, allowed)
        }
        reactions.failStarsAmount = { [weak self] amount, messageId in
            guard let self else { return }
            _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
                if let peer { (self as? any AccountContextProtocol)?.showStars(.reactions(peer, Int64(amount))) }
            })
        }
        reactions.successStarsAmount = { [weak self] in self?.starsContext.add(balance: $0) }
        reactions.starsDisabled = { [weak self] in if let self { LoomAppUI.toast(L.chatReaction.starsDisabled, for: hostWindow) } }
    }

    public func follow(in window: PlatformWindow, restricted: Bool = false, isActive: @escaping () -> Bool = { true }) {
        guard let context = self as? any AppAccountContext else { return }
        subscriptions.add(followServer(showTerms: { [weak context] in if !restricted, let context { LoomScreens.present("auth.terms", context: context) } }, showNotice: { [weak window] text, logOut in
            guard !restricted, let window else { return }
            let notice = ServerNotice()
            LoomAppUI.notice(text, logOut: logOut, for: window, closed: notice.end)
        }))
        guard !restricted else { return }
        subscriptions.add(askForLanguage(context))
        subscriptions.add(showLimitedAccountNotices(context, isAllowed: isActive))
        subscriptions.add(applyUpdateTextIfNeeded(engine).start())
    }

    private func observeFreeSpace() {
        let space: Signal<UInt64?, NoError> = deferred { [folder = account.basePath] in .single(freeSystemGigabytes(at: folder)) } |> runOn(.concurrentDefaultQueue())
        let checks = (space |> then(.complete() |> suspendAwareDelay(60 * 30, queue: .concurrentDefaultQueue()))) |> restart
        subscriptions.add(combineLatest(queue: .mainQueue(), checks, isKeyWindow, sharedContext.isPasscodeLocked).start(next: { [weak self] space, isKeyWindow, locked in
            guard let context = self as? any AppAccountContext, isKeyWindow, !locked, let space, space < 5 else { return }
            let now = Date().timeIntervalSince1970
            if let freeSpaceNoticeTime, freeSpaceNoticeTime + 60 * 60 * 3 >= now { return }
            freeSpaceNoticeTime = now
            showOutOfMemoryWarning(freeSpace: space, context: context)
        }))
    }

    private func observeChatThemes() {
        let engine = self.engine
        let prepared = preparedChatThemes(presentation: themeSignal, themes: engine.themes.getChatThemes(accountManager: sharedContext.accountManager), cacheWallpaper: { moveWallpaperToCache(engine: engine, wallpaper: $0) })
        subscriptions.add(((prepared |> then(.complete() |> suspendAwareDelay(20.0 * 60.0, queue: .concurrentDefaultQueue()))) |> restart).start(next: { [weak self] in
            _ = self?.emoticonThemesValue.swap($0)
            self?.chatThemesValue.set(.single($0))
        }))
    }

    open func deferredStartup() {
        subscriptions.add((sharedContext.isPasscodeLocked |> filter { !$0 } |> take(1)).start(next: { [engine] _ in Sender.resumeArchives(engine) }))
        subscriptions.add(HTMLWidgetStorage.shared.pruneDeletedMessages(engine: engine, basePath: account.basePath))
        _ = engine.payments.keepStarGiftsUpdated().start()
        _ = engine.peers.requestGlobalRecommendedChannelsIfNeeded().startStandalone()
        _ = engine.peers.requestRecommendedAppsIfNeeded().startStandalone()
        subscriptions.add(engine.peers.managedUpdatedRecentApps().startStandalone())
        subscriptions.add(requestApplicationIcons(engine: engine).start())
        subscriptions.add(updateCountries(engine: engine, accountManager: sharedContext.accountManager))
        subscriptions.add((contentSettingsConfiguration(network: account.network) |> deliverOnMainQueue).startStandalone(next: { [weak self] in self?.contentConfig = $0 }))
    }

    override open func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index) {
        DeliveredNotifications.clear(location.peerId, threadId: location.threadId, maxId: messageIndex.id, accountId: account.id)
        super.applyMaxReadIndex(for: location, contextHolder: contextHolder, messageIndex: messageIndex)
    }

    override open func cleanup() {
        if viewer?.accountId == account.id { closeGalleryViewer(false) }
        cleanupApp()
        super.cleanup()
    }

    deinit { cleanupApp() }

    private func cleanupApp() {
        chatThemesValue.set(.single([]))
        captureExclusionManager.cleanup()
        diceCache.cleanup()
        dockControl.clear()
    }
}
