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

public protocol TestContextDefaults: AnyObject {
    var allowsDefaults: Bool { get }
}

public extension TestContextDefaults {
    var allowsDefaults: Bool { true }
    func isLite(_ key: LiteModeKey) -> Bool { defaultValue(false) }

    fileprivate func requireDefaults() { guard allowsDefaults else { fatalError() } }

    fileprivate func defaultValue<T>(_ value: @autoclosure () -> T) -> T {
        requireDefaults()
        return value()
    }
}

public protocol TestAccountContext: AccountContextProtocol, TestContextDefaults {}

public extension TestAccountContext {
    var account: Account { fatalError() }
    var hostWindow: PlatformWindow { fatalError() }
    var engine: TelegramEngine { fatalError() }
    var myPeer: Peer? { defaultValue(nil) }
    var appConfiguration: AppConfiguration { .defaultValue }
    var limitConfiguration: LimitsConfiguration { defaultValue(.defaultValue) }
    var layout: SplitViewState { defaultValue(.dual) }
    var contentSettings: ContentSettings { defaultValue(.default) }
    var cancelGlobalSearch: ValuePromise<Bool> { fatalError() }
    var bindings: AccountContextBindings { fatalError() }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var globalPeerHandler: Promise<ChatLocation?> { fatalError() }
    var globalForumId: ValuePromise<PeerId?> { fatalError() }
    var globalLocationId: ChatLocation? { defaultValue(nil) }
    var isInGlobalSearch: Bool { get { fatalError() } set { fatalError() } }
    var contentConfig: ContentSettingsConfiguration { get { fatalError() } set { fatalError() } }
    var starsContext: StarsContext { fatalError() }
    var tonContext: StarsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }
    var blockedPeersContext: BlockedPeersContext { fatalError() }
    var webSessions: WebSessionsContext { fatalError() }
    var isPremium: Bool { defaultValue(false) }
    var isSupport: Bool { defaultValue(false) }
    var isExternal: Bool { defaultValue(true) }
    var timeDifference: TimeInterval { defaultValue(0) }
    var peerNameColors: PeerNameColors { defaultValue(.defaultValue) }
    var meUrlPrefix: String { defaultValue("https://t.me/") }
    var meUrlDisplayPrefix: String { defaultValue("t.me/") }
    var meUrlHost: String { defaultValue("t.me") }
    var timestamp: Int32 { defaultValue(0) }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { defaultValue(.single([])) }
    var isFrozen: Bool { defaultValue(false) }
    var cloudThemeList: Signal<[TelegramTheme], NoError> { defaultValue(.single([])) }
    var premiumLimits: PremiumLimitConfig { defaultValue(PremiumLimitConfig(appConfiguration: .defaultValue)) }
    var premiumOrder: PremiumPromoOrder { fatalError() }
    var autoplayMedia: AutoplayMediaPreferences { defaultValue(.defaultSettings) }
    var layoutValue: Signal<SplitViewState, NoError> { defaultValue(.single(.dual)) }
    var stickerSettings: StickerSettings { defaultValue(.defaultSettings) }
    var emojiGameInfo: EmojiGameInfo { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    var audioTranscriptionTrial: AudioTranscription.TrialState { defaultValue(.defaultValue) }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { defaultValue(.single(nil)) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { defaultValue(.single(0)) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) { requireDefaults() }
    func addRecentlyUsedPeer(peerId: PeerId) { requireDefaults() }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { defaultValue(false) }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { defaultValue(([], (0, 0))) }
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    var premiumIsBlocked: Bool { defaultValue(false) }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var isKeyWindow: Signal<Bool, NoError> { defaultValue(.single(true)) }
}

public protocol TestSharedContext: SharedAccountContextProtocol, TestContextDefaults {}

public extension TestSharedContext {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get { fatalError() } set { fatalError() } }
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { defaultValue(.single((nil, [], nil))) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { defaultValue(.single((nil, []))) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { defaultValue(.single(.defaultSettings)) }
    func beginNewAuth(testingEnvironment: Bool) { requireDefaults() }
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { requireDefaults() }
    var hasActiveCall: Bool { defaultValue(false) }
    func endCurrentCall() -> Signal<Bool, NoError> { defaultValue(.single(true)) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { defaultValue(.single(true)) }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) { requireDefaults() }
}
