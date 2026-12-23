import AppKit
import BuildConfig
import ColorPalette
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatListUI

final class ChatListSearchCaptionLayoutTests: XCTestCase {
    func testSearchRowMeasuresItsTitleWhileLayingOut() throws {
        UITestBootstrap.install()
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let user = TelegramUser(id: peerId, accessHash: nil, firstName: "Alice", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let topic = EngineChatList.ForumTopicData(id: 1, title: "Topic", iconFileId: nil, iconColor: 0, maxOutgoingReadMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), isUnread: false, threadPeer: nil)
        let item = ChatListRowItem(NSMakeSize(320, 60), context: SearchCaptionTestContext(peerId: accountId), stableId: .chatId(.chatList(peerId), peerId, 1), mode: .chat, messages: [], renderedPeer: EngineRenderedPeer(RenderedPeer(peer: user)), forumTopicItems: [topic], projectsSearchCaptions: true)
        let captions = try XCTUnwrap(item.searchCaptions)
        XCTAssertEqual(captions.title, "Alice"); XCTAssertGreaterThan(captions.titleHeight, 0)
        item.makeSize(480)
        XCTAssertEqual(item.searchCaptions?.titleHeight, captions.titleHeight)
    }
}

final class SearchCaptionTestContext: AccountContextProtocol, SharedAccountContextProtocol {
    var sharedContext: SearchCaptionTestContext { self }
    private let fixturePeerId: PeerId
    init(peerId: PeerId) { self.fixturePeerId = peerId }
    var peerId: PeerId { fixturePeerId }; var appConfiguration: AppConfiguration { .defaultValue }; var layout: SplitViewState { .single }; var baseSettings: BaseApplicationSettings { .defaultSettings }
    var account: Account { fatalError() }; var hostWindow: PlatformWindow { fatalError() }; var engine: TelegramEngine { fatalError() }; var myPeer: Peer? { fatalError() }
    var isPremium: Bool { fatalError() }; var isSupport: Bool { fatalError() }; var isExternal: Bool { fatalError() }; var timeDifference: TimeInterval { fatalError() }
    var limitConfiguration: LimitsConfiguration { fatalError() }; var peerNameColors: PeerNameColors { fatalError() }; var meUrlPrefix: String { fatalError() }
    var meUrlDisplayPrefix: String { fatalError() }; var meUrlHost: String { fatalError() }; var timestamp: Int32 { fatalError() }; var contentSettings: ContentSettings { fatalError() }
    var isCurrent: Bool { fatalError() }; var recentlyUserPeerIds: Signal<[PeerId], NoError> { fatalError() }; var cancelGlobalSearch: ValuePromise<Bool> { fatalError() }
    var bindings: AccountContextBindings { fatalError() }; var isFrozen: Bool { fatalError() }; var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { fatalError() }; var premiumOrder: PremiumPromoOrder { fatalError() }; var globalPeerHandler: Promise<ChatLocation?> { fatalError() }
    var globalForumId: ValuePromise<PeerId?> { fatalError() }; var globalLocationId: ChatLocation? { fatalError() }; var autoplayMedia: AutoplayMediaPreferences { fatalError() }
    var layoutValue: Signal<SplitViewState, NoError> { fatalError() }; var isInGlobalSearch: Bool { get { fatalError() } set { fatalError() } }; var stickerSettings: StickerSettings { fatalError() }
    var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { fatalError() }; var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { fatalError() }; var privacy: Signal<AccountPrivacySettings?, NoError> { fatalError() }; var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError() }
    var temporaryPassword: String? { fatalError() }; var premiumIsBlocked: Bool { fatalError() }; var contentConfig: ContentSettingsConfiguration { get { fatalError() } set { fatalError() } }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }; var starsContext: StarsContext { fatalError() }; var tonContext: StarsContext { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }; var activeSessionsContext: ActiveSessionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }
    var webSessions: WebSessionsContext { fatalError() }; var isKeyWindow: Signal<Bool, NoError> { fatalError() }; var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }
    var appEncryptionValue: AppEncryptionParameters { fatalError() }; var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { fatalError() }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { fatalError() }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { fatalError() }
    var hasActiveCall: Bool { fatalError() }; var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get { fatalError() } set { fatalError() } }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { fatalError() }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { fatalError() }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) { fatalError() }
    func addRecentlyUsedPeer(peerId: PeerId) { fatalError() }
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) { fatalError() }
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    func setTemporaryPwd(_ password: String) { fatalError() }; func resetTemporaryPwd() { fatalError() }; func isLite(_ key: LiteModeKey) -> Bool { fatalError() }
    func beginNewAuth(testingEnvironment: Bool) { fatalError() }; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { fatalError() }
    func dropCrossCall() { fatalError() }; func endCurrentCall() -> Signal<Bool, NoError> { fatalError() }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { fatalError() }
    func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) { fatalError() }
}
