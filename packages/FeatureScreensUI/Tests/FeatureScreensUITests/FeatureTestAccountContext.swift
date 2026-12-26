import Foundation
import BuildConfig
import ChatModeTypes
import ColorPalette
import InAppSettings
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme

final class FeatureTestSharedContext: SharedAccountContextProtocol, SharedAudioPlayer {
    var audio: APController?, endedAudio = 0
    var inlineAudioController: Signal<APController?, NoError> { .single(audio) }; func getAudioPlayer() -> APController? { audio }; func show(_ controller: APController, attachVisible: ((APController) -> Void)?) { audio = controller }; func endInlinePlayer(animated: Bool) { endedAudio += 1 }
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }; var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    var appEncryptionValue: AppEncryptionParameters { fatalError() }; var hasActiveCall: Bool { false }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func isLite(_ key: LiteModeKey) -> Bool { false }; func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}; func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }; func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
}

final class FeatureTestAccountContext: AccountContextProtocol {
    var premium = false; let sharedContext = FeatureTestSharedContext(); let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true); let globalPeerHandler = Promise<ChatLocation?>(nil); let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var offline: Account!; var account: Account { offline }; lazy var hostWindow: PlatformWindow = FeatureTestWindow(CGSize(width: 400, height: 300)); lazy var engine = TelegramEngine(account: account); var bindings: AccountContextBindings { fatalError() }
    var peerId: PeerId { testPeerId(Namespaces.Peer.CloudUser, 1) }; var myPeer: Peer? { nil }; var isPremium: Bool { premium }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isCurrent: Bool { true }; var isFrozen: Bool { false }; var cloudThemeList: Signal<[TelegramTheme], NoError> { .single([]) }; var debug: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var tonBalance: Int64 { 0 }; var isInGlobalSearch = false; var appConfiguration: AppConfiguration { .defaultValue }; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }; var meUrlDisplayPrefix: String { "t.me/" }; var meUrlHost: String { "t.me" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }
    var contentSettings: ContentSettings { .default }; var contentConfig: ContentSettingsConfiguration = .default; var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }
    var isKeyWindow: Signal<Bool, NoError> { .single(true) }; var starsGiveawayOptions: Signal<[StarsTopUpOption], NoError> { .single([]) }; var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }; var globalLocationId: ChatLocation?; var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }; var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var temporaryPassword: String? { nil }; var premiumIsBlocked: Bool { false }; var isTonAvailable: Bool { false }; var isStarsAvailable: Bool { false }
    var isPremiumPurchaseBlocked: Bool { false }; var isAccountFrozen: Bool { false }; var accountFrozenSince: Int32? { nil }; var accountFrozenUntil: Int32? { nil }; var accountFreezeAppealUrl: String? { nil }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }; lazy var starsContext = engine.payments.peerStarsContext(); var tonContext: StarsContext { fatalError() }; var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var webSessions: WebSessionsContext { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func setTemporaryPwd(_ password: String) {}; func resetTemporaryPwd() {}; func isLite(_ key: LiteModeKey) -> Bool { false }; func showPremiumLimit(type: Any) {}; func copyToClipboard(_ text: String) {}
}
