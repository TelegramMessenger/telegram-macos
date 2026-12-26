import BuildConfig
import ColorPalette
import Foundation
import InAppSettings
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

open class TestAccountContext: AccountContextProtocol, SharedAccountContextProtocol {
    private let isStrict: Bool, window: PlatformWindow?, id: PeerId?
    private let search = ValuePromise<Bool>(false, ignoreRepeated: true), peerHandler = Promise<ChatLocation?>(nil), forumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    private var searches = false, content = ContentSettingsConfiguration.default, settings = ContentSettings.default, location: ChatLocation?, menuItems: (() -> [ContextMenuItem])?

    public init(peerId: PeerId? = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), window: PlatformWindow? = nil, strict: Bool = false) {
        (id, self.window, isStrict) = (peerId, window, strict)
    }

    private func answer<Answer>(_ value: @autoclosure () -> Answer, _ member: String = #function) -> Answer {
        precondition(!isStrict, "The test doesn't expect \(member)")
        return value()
    }

    open var sharedContext: TestAccountContext { self }
    open var hostWindow: PlatformWindow { window! }
    open var peerId: PeerId { id! }
    open var appConfiguration: AppConfiguration { .defaultValue }
    open var baseSettings: BaseApplicationSettings { .defaultSettings }

    open var account: Account { fatalError() }
    open var engine: TelegramEngine { fatalError() }
    open var bindings: AccountContextBindings { fatalError() }
    open var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }
    open var appEncryptionValue: AppEncryptionParameters { fatalError() }
    open var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    open var premiumOrder: PremiumPromoOrder { fatalError() }
    open var emojiGameInfo: EmojiGameInfo { fatalError() }
    open var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    open var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    open var starsContext: StarsContext { fatalError() }
    open var tonContext: StarsContext { fatalError() }
    open var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    open var activeSessionsContext: ActiveSessionsContext { fatalError() }
    open var blockedPeersContext: BlockedPeersContext { fatalError() }
    open var webSessions: WebSessionsContext { fatalError() }
    open func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    open func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }

    open var myPeer: Peer? { answer(nil) }
    open var isPremium: Bool { answer(false) }
    open var isSupport: Bool { answer(false) }
    open var isExternal: Bool { answer(true) }
    open var isFrozen: Bool { answer(false) }
    open var debug: Bool { answer(false) }
    open var premiumIsBlocked: Bool { answer(false) }
    open var hasActiveCall: Bool { answer(false) }
    open var timeDifference: TimeInterval { answer(0) }
    open var timestamp: Int32 { answer(0) }
    open var limitConfiguration: LimitsConfiguration { answer(.defaultValue) }
    open var peerNameColors: PeerNameColors { answer(.defaultValue) }
    open var meUrlPrefix: String { answer("https://t.me/") }
    open var meUrlDisplayPrefix: String { answer("t.me/") }
    open var meUrlHost: String { answer("t.me") }
    open var layout: SplitViewState { answer(.dual) }
    open var layoutValue: Signal<SplitViewState, NoError> { answer(.single(.dual)) }
    open var isKeyWindow: Signal<Bool, NoError> { answer(.single(true)) }
    open var contentSettings: ContentSettings { get { answer(settings) } set { settings = answer(newValue) } }
    open var contentConfig: ContentSettingsConfiguration { get { answer(content) } set { content = answer(newValue) } }
    open var recentlyUserPeerIds: Signal<[PeerId], NoError> { answer(.single([])) }
    open var cloudThemeList: Signal<[TelegramTheme], NoError> { answer(.single([])) }
    open var cancelGlobalSearch: ValuePromise<Bool> { answer(search) }
    open var isInGlobalSearch: Bool { get { answer(searches) } set { searches = answer(newValue) } }
    open var globalPeerHandler: Promise<ChatLocation?> { answer(peerHandler) }
    open var globalForumId: ValuePromise<PeerId?> { answer(forumId) }
    open var globalLocationId: ChatLocation? { get { answer(location) } set { location = answer(newValue) } }
    open var premiumLimits: PremiumLimitConfig { answer(PremiumLimitConfig(appConfiguration: .defaultValue)) }
    open var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { answer(([], (0, 0))) }
    open var autoplayMedia: AutoplayMediaPreferences { answer(.defaultSettings) }
    open var stickerSettings: StickerSettings { answer(.defaultSettings) }
    open var audioTranscriptionTrial: AudioTranscription.TrialState { answer(.defaultValue) }
    open var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { answer(.single((nil, [], nil))) }
    open var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { answer(.single((nil, []))) }
    open var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { answer(.single(.defaultSettings)) }
    open var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get { answer(menuItems) } set { menuItems = answer(newValue) } }

    open func isLite(_ key: LiteModeKey) -> Bool { answer(false) }
    open func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { answer(.single(nil)) }
    open func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { answer(.single(0)) }
    open func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) { answer(()) }
    open func addRecentlyUsedPeer(peerId: PeerId) { answer(()) }
    open func beginNewAuth(testingEnvironment: Bool) { answer(()) }
    open func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { answer(()) }
    open func endCurrentCall() -> Signal<Bool, NoError> { answer(.single(true)) }
    open func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { answer(.single(true)) }
    open func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) { answer(()) }
}
