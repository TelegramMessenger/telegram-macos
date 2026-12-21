import AppKit
import BuildConfig
import ChatModeTypes
import ColorPalette
import InAppSettings
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import XCTest
@testable import FeatureScreensUI

private final class StubSharedContext: SharedAccountContextProtocol {
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }; var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    var appEncryptionValue: AppEncryptionParameters { fatalError() }; var hasActiveCall: Bool { false }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .single((nil, [], nil)) }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .single((nil, [])) }
    var baseSettings: BaseApplicationSettings { .defaultSettings }; var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(.defaultSettings) }
    func isLite(_ key: LiteModeKey) -> Bool { false }; func beginNewAuth(testingEnvironment: Bool) {}; func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}; func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }; func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }; func updateStatusBarImage(_ image: NSImage?) {}
}

private final class StubAccountContext: AccountContextProtocol {
    let sharedContext = StubSharedContext(); let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true); let globalPeerHandler = Promise<ChatLocation?>(nil); let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var account: Account { fatalError() }; var window: Window { fatalError() }; var engine: TelegramEngine { fatalError() }; var bindings: AccountContextBindings { fatalError() }
    var peerId: PeerId { testPeerId(Namespaces.Peer.CloudUser, 1) }; var myPeer: Peer? { nil }; var isPremium: Bool { false }; var isSupport: Bool { false }; var isExternal: Bool { true }; var isCurrent: Bool { true }; var isFrozen: Bool { false }; var debug: Bool { false }
    var timeDifference: TimeInterval { 0 }; var timestamp: Int32 { 0 }; var tonBalance: Int64 { 0 }; var isInGlobalSearch = false; var appConfiguration: AppConfiguration { .defaultValue }; var limitConfiguration: LimitsConfiguration { .defaultValue }; var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }; var meUrlDisplayPrefix: String { "t.me/" }; var meUrlHost: String { "t.me" }; var layout: SplitViewState { .dual }; var layoutValue: Signal<SplitViewState, NoError> { .single(.dual) }
    var contentSettings: ContentSettings { .default }; var contentConfig: ContentSettingsConfiguration = .default; var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }; var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    var isKeyWindow: Signal<Bool, NoError> { .single(true) }; var starsGiveawayOptions: Signal<[StarsTopUpOption], NoError> { .single([]) }; var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: .defaultValue) }; var premiumOrder: PremiumPromoOrder { fatalError() }; var globalLocationId: ChatLocation? { nil }; var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var stickerSettings: StickerSettings { .defaultSettings }; var emojiGameInfo: EmojiGameInfo { fatalError() }; var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }; var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { ([], (0, 0)) }; var temporaryPassword: String? { nil }; var premiumIsBlocked: Bool { false }; var isTonAvailable: Bool { false }; var isStarsAvailable: Bool { false }
    var isPremiumPurchaseBlocked: Bool { false }; var isAccountFrozen: Bool { false }; var accountFrozenSince: Int32? { nil }; var accountFrozenUntil: Int32? { nil }; var accountFreezeAppealUrl: String? { nil }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }; var starsContext: StarsContext { fatalError() }; var tonContext: StarsContext { fatalError() }; var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }; var blockedPeersContext: BlockedPeersContext { fatalError() }; var webSessions: WebSessionsContext { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}; func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }; func setTemporaryPwd(_ password: String) {}; func resetTemporaryPwd() {}; func isLite(_ key: LiteModeKey) -> Bool { false }; func showPremiumLimit(type: Any) {}; func copyToClipboard(_ text: String) {}
}

final class ShareBehaviorTests: XCTestCase {
    private let context = StubAccountContext()

    func testDeliveryStatusFirstResultAndAITargets() {
        let p = testPeerId(Namespaces.Peer.CloudUser, 10)
        let m1 = MessageId(peerId: p, namespace: Namespaces.Message.Cloud, id: 1), m2 = MessageId(peerId: p, namespace: Namespaces.Message.Cloud, id: 2)
        for (exp, res, status) in [(0, [], .notAttempted), (1, nil, .unknown), (2, [m1], .unknown), (2, [m1, m2], .accepted), (2, [m1, nil], .partial), (2, [nil, nil], .rejected)] as [(Int, [MessageId?]?, ShareDeliveryStatus)] {
            XCTAssertEqual(ShareDeliveryPart(expectedCount: exp, result: res).status, status)
        }
        let acc = ShareDeliveryPart(expectedCount: 1, result: [m1]), rej = ShareDeliveryPart(expectedCount: 1, result: [nil]), unk = ShareDeliveryPart(expectedCount: 1, result: nil), na = ShareDeliveryPart(expectedCount: 0, result: [])
        for (comment, content, status) in [(nil, acc, .accepted), (rej, acc, .partial), (unk, acc, .unknown), (rej, rej, .rejected), (nil, na, .notAttempted)] as [(ShareDeliveryPart?, ShareDeliveryPart, ShareDeliveryStatus)] {
            XCTAssertEqual(ShareRecipientDelivery(peerId: p, comment: comment, content: content).status, status)
        }
        let del: (ShareDeliveryPart) -> ShareRecipientDelivery = { ShareRecipientDelivery(peerId: p, comment: nil, content: $0) }
        for (deliveries, expected) in [([], .unknown), ([del(na)], .unknown), ([del(unk)], .unknown), ([del(acc)], .accepted), ([del(acc), del(rej)], .partiallyAccepted), ([del(rej)], .rejected)] as [([ShareRecipientDelivery], SharePickerResult)] {
            XCTAssertEqual(SharePickerResult(deliveries: deliveries), expected)
        }
        let exp = expectation(description: "firstResult"); var values: [Int] = []
        let d1 = shareFirstResult(Signal<Int, String>.complete(), or: 99).start(next: { values.append($0) }, completed: { _ = shareFirstResult(Signal<Int, String>.single(7), or: 99).start(next: { values.append($0) }, completed: { exp.fulfill() }) })
        wait(for: [exp], timeout: 1.0); d1.dispose(); XCTAssertEqual(values, [99, 7])

        let u1 = testUser(10, first: "Alpha"), u2 = testUser(20, first: "Beta")
        let t1 = ShareAITarget(id: 2, title: "Alpha Bot", status: "ready", peer: u1, date: 100), t2 = ShareAITarget(id: 1, title: "Beta Helper", status: "ready", peer: u2, date: 100), t3 = ShareAITarget(id: 3, title: "alpha recent", status: "ready", peer: u1, date: 200)
        XCTAssertTrue(t1 == ShareAITarget(id: 2, title: "Alpha Bot", status: "ready", peer: u1, date: 100) && t1 != t2 && ShareAITargets.isFolder(ShareAITargets.folder) && !ShareAITargets.isFolder(.allChats))
        XCTAssertTrue(ShareAITargets.tabs([ShareAITargets.folder], hasTargets: false).isEmpty && ShareAITargets.tabs([], hasTargets: true) == [.allChats, ShareAITargets.folder] && ShareAITargets.tabs([.allChats, ShareAITargets.folder], hasTargets: true) == [.allChats, ShareAITargets.folder])
        XCTAssertEqual(ShareAITargets.matching([t1, t2, t3], query: "   ").map(\.id), [3, 1, 2])
        XCTAssertEqual(ShareAITargets.matching([t1, t2, t3], query: "ALPHA").map(\.id), [3, 2])
    }

    func testPeerFilteringShareObjects() {
        let u = testUser(2, first: "Alice", last: "Smith", phone: "+123"), bot = testUser(3, botFlags: [])
        let broadcast = testChannel(4, broadcast: true, username: "news", admin: true), group = testChannel(5, broadcast: false), bannedMedia = testChannel(6, broadcast: false, banned: [.banSendMedia])
        let sc = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 7), creationDate: 0, regularPeerId: u.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let comm = TelegramCommunity(id: testPeerId(Namespaces.Peer.CloudChannel, 8), accessHash: nil, title: "Community", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)

        let fUsers = SharefilterCallbackObject(context, limits: ["users"]) { _, _ in .complete() }
        XCTAssertTrue(fUsers.possibilityPerformTo(u) && !fUsers.possibilityPerformTo(bot) && !fUsers.possibilityPerformTo(group) && !fUsers.possibilityPerformTo(broadcast))
        let fAll = SharefilterCallbackObject(context, limits: ["users", "bots", "groups", "channels"]) { _, _ in .complete() }
        XCTAssertTrue(fAll.possibilityPerformTo(bot) && fAll.possibilityPerformTo(group) && fAll.possibilityPerformTo(broadcast))
        let ptUsers = ShareCallbackPeerTypesObject(context, peerTypes: [.users]) { _ in .complete() }, ptGroups = ShareCallbackPeerTypesObject(context, peerTypes: [.groups]) { _ in .complete() }
        XCTAssertTrue(ptUsers.possibilityPerformTo(u) && ptUsers.possibilityPerformTo(bot) && !ptUsers.possibilityPerformTo(group) && ptGroups.possibilityPerformTo(group) && !ptGroups.possibilityPerformTo(u))

        let sel = SelectCallbackObject(context, defaultSelectedIds: [], additionTopItems: nil, limit: 5, limitReachedText: "Max", callback: { _ in .complete() })
        XCTAssertTrue(!sel.selectTopics && sel.canSelectCommunity && !sel.hasFolders && !sel.hasCaptionView && sel.blockCaptionView && sel.alwaysEnableDone && sel.searchPlaceholderKey == "ChatList.Add.Placeholder" && !sel.possibilityPerformTo(sc) && sel.possibilityPerformTo(u) && canDisplaySharePeer(comm, share: sel))

        let link = ShareLinkObject(context, link: "https://t.me/hello%20world", text: " hi ")
        XCTAssertTrue(link.link == "https://t.me/hello world" && link.hasLink && link.messagesCount == 1 && link.outgoingMessageCount(comment: nil) == 1 && shareAIContent(link) == .text("hi\nhttps://t.me/hello world"))

        let contact = ShareContactObject(context, user: u), media = contact.media as? TelegramMediaContact
        XCTAssertTrue(contact.messagesCount == 1 && media?.firstName == "Alice" && media?.lastName == "Smith" && media?.phoneNumber == "+123")
        let story = ShareStoryObject(context, media: contact.media, hasLink: true, storyId: StoryId(peerId: u.id, id: 1), additionTopItems: nil, repostAction: {})
        XCTAssertTrue(story.hasLink && !story.possibilityPerformTo(sc) && !story.possibilityPerformTo(bannedMedia) && story.possibilityPerformTo(u))

        let msg = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: broadcast.id, namespace: Namespaces.Message.Cloud, id: 42), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: broadcast, text: "hi", attributes: [], media: [], peers: SimpleDictionary([broadcast.id: broadcast]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let msgObj = ShareMessageObject(context, msg), replyObj = ReplyForwardMessageObject(context, message: msg, subject: EngineMessageReplySubject(messageId: msg.id, quote: nil, innerSubject: nil))
        XCTAssertTrue(msgObj.link == "https://t.me/news/42" && msgObj.hasLink && msgObj.messagesCount == 1 && shareAIContent(msgObj) == .messages([msg.id]))
        XCTAssertTrue(!replyObj.multipleSelection && replyObj.messagesCount == 1 && !replyObj.possibilityPerformTo(sc) && replyObj.possibilityPerformTo(u))
    }
}
