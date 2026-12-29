import Foundation
import SwiftSignalKit
import TelegramCore
import LoomUI; import PlatformServices
import ColorPalette
import InAppSettings

public protocol NavigationChat: AnyObject {
    var navigationChat: (location: ChatLocation, updates: Signal<ChatLocation, NoError>)? { get }
}

public protocol AccountContextProtocol: AnyObject {
    associatedtype Shared: SharedAccountContextProtocol
    var sharedContext: Shared { get }

    var account: Account { get }
    var hostWindow: PlatformWindow { get }
    var engine: TelegramEngine { get }
    var peerId: EnginePeer.Id { get }
    var myPeer: EngineRawPeer? { get }

    var isPremium: Bool { get }
    var isSupport: Bool { get }
    var isExternal: Bool { get }
    var timeDifference: TimeInterval { get }

    var appConfiguration: AppConfiguration { get }
    var limitConfiguration: LimitsConfiguration { get }
    var peerNameColors: PeerNameColors { get }
    var meUrlPrefix: String { get }
    var meUrlDisplayPrefix: String { get }
    var meUrlHost: String { get }

    var layout: SplitViewState { get }
    var timestamp: Int32 { get }
    var contentSettings: ContentSettings { get }
    var recentlyUserPeerIds: Signal<[EnginePeer.Id], NoError> { get }
    var cancelGlobalSearch: ValuePromise<Bool> { get }
    var bindings: AccountContextBindings { get }
    var isFrozen: Bool { get }

    #if !SHARE
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { get }
    var premiumLimits: PremiumLimitConfig { get }
    var premiumOrder: PremiumPromoOrder { get }
    var cloudThemeList: Signal<[TelegramTheme], NoError> { get }
    var autoplayMedia: AutoplayMediaPreferences { get }
    var layoutValue: Signal<SplitViewState, NoError> { get }
    var isInGlobalSearch: Bool { get set }
    var stickerSettings: StickerSettings { get }
    var emojiGameInfo: EmojiGameInfo { get }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput
    var audioTranscriptionTrial: AudioTranscription.TrialState { get }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError>
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError>
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index)
    func addRecentlyUsedPeer(peerId: EnginePeer.Id)
    var giftAuctionsManager: GiftAuctionsManager { get }
    var debug: Bool { get }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { get }
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext
    #endif
    func isLite(_ key: LiteModeKey) -> Bool

    #if !SHARE
    var premiumIsBlocked: Bool { get }
    var contentConfig: ContentSettingsConfiguration { get set }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { get }
    var starsContext: StarsContext { get }
    var tonContext: StarsContext { get }
    var starsSubscriptionsContext: StarsSubscriptionsContext { get }
    var activeSessionsContext: ActiveSessionsContext { get }
    var blockedPeersContext: BlockedPeersContext { get }
    var webSessions: WebSessionsContext { get }
    var isKeyWindow: Signal<Bool, NoError> { get }
    #endif
}

#if !SHARE
public extension AccountContextProtocol {
    func limit(_ limit: PremiumLimit) -> Int { premiumLimits.value(limit, premium: isPremium) }
}
public extension StarsContext {
    var knownBalance: Signal<StarsAmount, NoError> { state |> filter { $0 != nil } |> take(1) |> map { $0!.balance } |> deliverOnMainQueue }
}
#endif

private final class AccountPeerObservation {
    typealias Trial = AudioTranscription.TrialState

    private let trial: () -> Signal<Trial, NoError>
    private let updatePeer: (EngineRawPeer?, Bool) -> Void
    private let updateTrial: (Trial) -> Void
    private let trialDisposable = MetaDisposable()
    private let disposed = Atomic(value: false)
    private var premium: Bool?
    private var revision = 0

    init(trial: @escaping () -> Signal<Trial, NoError>, updatePeer: @escaping (EngineRawPeer?, Bool) -> Void, updateTrial: @escaping (Trial) -> Void) {
        self.trial = trial
        self.updatePeer = updatePeer
        self.updateTrial = updateTrial
    }

    func dispose() {
        _ = disposed.swap(true)
        trialDisposable.dispose()
    }

    private func isCurrent(_ revision: Int) -> Bool {
        self.revision == revision && !disposed.with({ $0 })
    }

    func receive(_ peer: EnginePeer?) {
        guard Queue.mainQueue().isCurrent() else {
            Queue.mainQueue().justDispatch { [weak self] in self?.receive(peer) }
            return
        }
        guard !disposed.with({ $0 }) else { return }
        let premium = peer?.isPremium ?? false
        let changed = self.premium != premium
        if changed {
            self.premium = premium
            revision += 1
        }
        let current = revision
        updatePeer(peer?._asPeer(), premium)
        guard changed, isCurrent(current) else { return }
        if premium {
            trialDisposable.set(nil)
            receive(Trial(remainingCount: 1), revision: current)
        } else {
            let reader = trial().start(next: { [weak self] value in
                self?.receive(value, revision: current)
            })
            if isCurrent(current) {
                trialDisposable.set(reader)
            } else {
                reader.dispose()
            }
        }
    }

    private func receive(_ value: Trial, revision: Int) {
        guard Queue.mainQueue().isCurrent() else {
            Queue.mainQueue().justDispatch { [weak self] in self?.receive(value, revision: revision) }
            return
        }
        if isCurrent(revision) {
            updateTrial(value)
        }
    }
}

public func observeAccountPeer(
    _ peers: Signal<EnginePeer?, NoError>,
    trial: @escaping () -> Signal<AudioTranscription.TrialState, NoError>,
    updatePeer: @escaping (EngineRawPeer?, Bool) -> Void,
    updateTrial: @escaping (AudioTranscription.TrialState) -> Void
) -> Disposable {
    let observer = AccountPeerObservation(trial: trial, updatePeer: updatePeer, updateTrial: updateTrial)
    let peerDisposable = peers.startStrict(next: observer.receive)
    return ActionDisposable {
        observer.dispose()
        peerDisposable.dispose()
    }
}

#if !SHARE
public extension AccountContextProtocol {
    func isSensitive(_ message: EngineRawMessage) -> Bool {
        !contentConfig.sensitiveContentEnabled && message.isSensitiveContent(platform: "ios", contentSettings: contentSettings)
    }

    func coversMedia(of message: EngineRawMessage) -> Bool {
        message.attributes.contains { $0 is MediaSpoilerMessageAttribute } || isSensitive(message)
    }
}
#endif
