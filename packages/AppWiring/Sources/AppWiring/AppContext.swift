import CaptureExclusion
import ChatHistoryModel
import FeatureNavigation
import Foundation
import HiddenChats
import InlineStickers
import InputDataUI
import ChatModeTypes
import TelegramMedia
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TelegramHelpers

open class AppContext<Shared: SharedAccountContextProtocol>: AccountContextCore<Shared>, CaptureExclusionContextProviding, ChatThemesContextProviding, FetchManagerContextProviding, InlineStickersContextProviding, ReactionsContextProviding {
    public let captureExclusionManager = CaptureExclusionManager()
    public let currentCountriesConfiguration = Atomic(value: CountriesConfiguration(countries: []))
    public let fetchManager: FetchManager
    public let inlinePacksContext: InlineStickersContext
    public let reactions: Reactions
    public private(set) lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: engine)

    private var interfaceStates: [PeerAndThreadId: ChatInterfaceTempState] = [:]
    private let chatThemesValue = Promise<[(ChatTheme, TelegramPresentationTheme)]>([])
    private let emoticonThemesValue = Atomic<[(ChatTheme, TelegramPresentationTheme)]>(value: [])
    public var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { chatThemesValue.get() |> deliverOnMainQueue }
    public var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { emoticonThemesValue.with { $0 } }

    private var hiddenChats: HiddenChatsContext { HiddenChatsContext.context(for: account) }
    override open var recentlyUserPeerIds: Signal<[PeerId], NoError> {
        combineLatest(super.recentlyUserPeerIds, hiddenChats.visibility) |> map { peerIds, visibility in peerIds.filter { visibility.isVisible($0) } }
    }
    public var visibleRecentlyPeerUsed: [PeerId] { recentlyPeerUsed.filter(hiddenChats.current.isVisible) }

    override public init(engine: TelegramEngine, sharedContext: Shared, window: PlatformWindow, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil,
                         walletAvailability: ValuePromise<Bool>? = nil, configurationChanged: @escaping (AppConfiguration) -> Void = { _ in }) {
        let postbox = engine.account.postbox
        inlinePacksContext = InlineStickersContext(postbox: postbox, engine: engine)
        fetchManager = FetchManagerImpl(postbox: postbox, storeManager: DownloadedMediaStoreManagerImpl(postbox: postbox, accountManager: sharedContext.accountManager))
        reactions = Reactions(engine)
        repliesPeerId = engine.account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        super.init(engine: engine, sharedContext: sharedContext, window: window, isSupport: isSupport, isExternal: isExternal, initialData: initialData, walletAvailability: walletAvailability, configurationChanged: configurationChanged)
        connectReactions()
        observeChatThemes()
        DispatchQueue.global(qos: .userInitiated).async { [currentCountriesConfiguration] in
            let bundled = CountriesConfiguration(countries: loadCountryCodes())
            _ = currentCountriesConfiguration.modify { $0.countries.isEmpty ? bundled : $0 }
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

    private func observeChatThemes() {
        let postbox = account.postbox
        let prepared = preparedChatThemes(presentation: themeSignal, themes: engine.themes.getChatThemes(accountManager: sharedContext.accountManager), cacheWallpaper: { moveWallpaperToCache(postbox: postbox, wallpaper: $0) })
        subscriptions.add(((prepared |> then(.complete() |> suspendAwareDelay(20.0 * 60.0, queue: .concurrentDefaultQueue()))) |> restart).start(next: { [weak self] in
            _ = self?.emoticonThemesValue.swap($0)
            self?.chatThemesValue.set(.single($0))
        }))
    }

    open func deferredStartup() {
        _ = engine.payments.keepStarGiftsUpdated().start()
        _ = engine.peers.requestGlobalRecommendedChannelsIfNeeded().startStandalone()
        _ = engine.peers.requestRecommendedAppsIfNeeded().startStandalone()
        subscriptions.add(engine.peers.managedUpdatedRecentApps().startStandalone())
        subscriptions.add((engine.localization.getCountriesList(accountManager: sharedContext.accountManager, langCode: nil) |> deliverOnMainQueue).start(next: { [currentCountriesConfiguration] in
            _ = currentCountriesConfiguration.swap(CountriesConfiguration(countries: $0))
        }))
        subscriptions.add((contentSettingsConfiguration(network: account.network) |> deliverOnMainQueue).startStandalone(next: { [weak self] in self?.contentConfig = $0 }))
    }

    override open func cleanup() {
        cleanupApp()
        super.cleanup()
    }

    deinit { cleanupApp() }

    private func cleanupApp() {
        chatThemesValue.set(.single([]))
        captureExclusionManager.cleanup()
    }

    public func setChatInterfaceTempState(_ state: ChatInterfaceTempState, for peerId: PeerId, threadId: Int64?) {
        interfaceStates[PeerAndThreadId(peerId: peerId, threadId: threadId)] = state.editState == nil ? nil : state
    }

    public func getChatInterfaceTempState(_ peerId: PeerId?, threadId: Int64?) -> ChatInterfaceTempState? {
        peerId.flatMap { interfaceStates[PeerAndThreadId(peerId: $0, threadId: threadId)] }
    }
}
