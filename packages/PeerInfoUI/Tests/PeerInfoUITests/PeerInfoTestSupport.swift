import AppKit
import BuildConfig
import ColorPalette
import HostedRows
import InAppSettings
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import PeerInfoUI

final class StubHostedRow: HostedRowItem {
    var value: CGFloat
    init(_ id: Int, height: CGFloat, width: CGFloat = 400) {
        value = height
        super.init(NSMakeSize(width, 0), stableId: AnyHashable(id))
    }
    override var height: CGFloat { value }
}

func peerInfoInsert(_ rows: [HostedRowItem]) -> PeerInfoTransition {
    PeerInfoTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [])
}

func testLightEnvironment() -> LoomUIEnvironment {
    LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
}

func testUser(id: Int64 = 1, firstName: String? = "User", lastName: String? = nil, username: String? = nil,
              phone: String? = nil, botInfo: BotUserInfo? = nil, flags: UserInfoFlags = [],
              nameColor: PeerColor? = nil, profileColor: PeerNameColor? = nil) -> TelegramUser {
    TelegramUser(
        id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
        accessHash: nil, firstName: firstName, lastName: lastName, username: username, phone: phone, photo: [],
        botInfo: botInfo, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil,
        nameColor: nameColor, backgroundEmojiId: nil, profileColor: profileColor, profileBackgroundEmojiId: nil,
        subscriberCount: nil, verificationIconFileId: nil
    )
}

func testChannel(id: Int64, title: String = "Group", flags: TelegramChannelFlags = [],
                 adminRights: TelegramChatAdminRights? = nil, broadcast: Bool = false,
                 defaultBans: TelegramChatBannedRights? = nil) -> TelegramChannel {
    TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
        accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0,
        participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: flags, restrictionInfo: nil, adminRights: adminRights, bannedRights: nil, defaultBannedRights: defaultBans,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
    )
}

func testUserArgs(context: EntryTestContext = EntryTestContext(), peerId: PeerId, state: UserInfoState = UserInfoState()) -> UserInfoArguments<EntryTestContext> {
    UserInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
}

func testGroupArgs(context: EntryTestContext = EntryTestContext(), peerId: PeerId, state: PeerInfoManagedState = PeerInfoManagedState()) -> GroupInfoArguments<EntryTestContext> {
    GroupInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
}

func testChannelArgs(context: EntryTestContext = EntryTestContext(), peerId: PeerId, state: PeerInfoManagedState = PeerInfoManagedState()) -> ChannelInfoArguments<EntryTestContext> {
    ChannelInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
}

enum PeerInfoEditPageRuntime {
    static func make(_ document: Document, record: Value, editing: PeerInfoEditEditing?, environment: LoomEnvironment? = nil, width: CGFloat = 380) -> LoomRuntime {
        guard case var .record(edit) = record else { preconditionFailure() }
        edit["key"] = ""; edit["width"] = .double(Double(width)); edit["coloured"] = .bool(false); edit["cardFill"] = "#00000000"
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.implementAction("ui.publish") { input, _ in
            guard case let .list(command) = input.first, command.first == "editInput" else { return }
            let args = Array(command.dropFirst())
            guard let rawId = args.first?.asString, let id = PeerInfoEditFieldId(rawValue: rawId),
                  let text = args.dropFirst().first?.asString else { return }
            editing?.input(id: id, text: text, entities: args.dropFirst(2).first)
        }
        let rows: Value = .list([.record(["id": 1, "media": "peerinfo-row:1", "height": 2_000, "x": 0, "edit": .record(edit)])])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["rows": rows], libraries: libraries, trust: .app)
        _ = runtime.handle("updateEdit", [.record(["cards": .list([.record(edit)])])])
        runtime.activateSources()
        _ = runtime.flush()
        runtime.root.forEachDescendant { list in
            if list.isLazy { for index in 0 ..< list.rowCount { _ = runtime.realize(list, row: index) } }
        }
        return runtime
    }
}

class EntryTestContext: AccountContextProtocol, SharedAccountContextProtocol {
    var sharedContext: EntryTestContext { self }
    var account: Account { fatalError() }
    private let testWindow: Window?
    private let fixturePeerId: PeerId?
    var hostWindow: PlatformWindow { testWindow! }
    init(window: Window? = nil, fixturePeerId: PeerId? = nil) { self.testWindow = window; self.fixturePeerId = fixturePeerId }
    var engine: TelegramEngine { fatalError() }
    var peerId: PeerId { fixturePeerId! }
    var myPeer: Peer? { fatalError() }
    var isPremium: Bool { fatalError() }
    var isSupport: Bool { fatalError() }
    var isExternal: Bool { fatalError() }
    var timeDifference: TimeInterval { fatalError() }
    var appConfiguration: AppConfiguration { .defaultValue }
    var limitConfiguration: LimitsConfiguration { fatalError() }
    var peerNameColors: PeerNameColors { fatalError() }
    var meUrlPrefix: String { "https://t.me/" }
    var meUrlDisplayPrefix: String { fatalError() }
    var meUrlHost: String { fatalError() }
    var layout: SplitViewState { fatalError() }
    var timestamp: Int32 { fatalError() }
    var contentSettings: ContentSettings { fatalError() }
    var isCurrent: Bool { fatalError() }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { fatalError() }
    var cancelGlobalSearch: ValuePromise<Bool> { fatalError() }
    var bindings: AccountContextBindings { fatalError() }
    var isFrozen: Bool { fatalError() }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { fatalError() }
    var premiumOrder: PremiumPromoOrder { fatalError() }
    var globalPeerHandler: Promise<ChatLocation?> { fatalError() }
    var globalForumId: ValuePromise<PeerId?> { fatalError() }
    var globalLocationId: ChatLocation? { fatalError() }
    var autoplayMedia: AutoplayMediaPreferences { fatalError() }
    var layoutValue: Signal<SplitViewState, NoError> { fatalError() }
    var isInGlobalSearch: Bool { get { fatalError() } set { fatalError() } }
    var stickerSettings: StickerSettings { fatalError() }
    var emojiGameInfo: EmojiGameInfo { fatalError() }
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { fatalError() }
    var audioTranscriptionTrial: AudioTranscription.TrialState { fatalError() }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { fatalError() }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { fatalError() }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) { fatalError() }
    func addRecentlyUsedPeer(peerId: PeerId) { fatalError() }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { fatalError() }
    var privacy: Signal<AccountPrivacySettings?, NoError> { fatalError() }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError() }
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) { fatalError() }
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    var temporaryPassword: String? { fatalError() }
    func setTemporaryPwd(_ password: String) -> Void { fatalError() }
    func resetTemporaryPwd() { fatalError() }
    func isLite(_ key: LiteModeKey) -> Bool { fatalError() }
    var premiumIsBlocked: Bool { fatalError() }
    var contentConfig: ContentSettingsConfiguration { get { fatalError() } set { fatalError() } }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    var starsContext: StarsContext { fatalError() }
    var tonContext: StarsContext { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    var activeSessionsContext: ActiveSessionsContext { fatalError() }
    var blockedPeersContext: BlockedPeersContext { fatalError() }
    var webSessions: WebSessionsContext { fatalError() }
    var isKeyWindow: Signal<Bool, NoError> { fatalError() }
    var accountManager: AccountManager<TelegramAccountManagerTypes> { fatalError() }
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { fatalError() }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { fatalError() }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { fatalError() }
    func beginNewAuth(testingEnvironment: Bool) { fatalError() }
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) { fatalError() }
    var hasActiveCall: Bool { fatalError() }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { get { fatalError() } set { fatalError() } }
    func dropCrossCall() { fatalError() }
    func endCurrentCall() -> Signal<Bool, NoError> { fatalError() }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { fatalError() }
    func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) { fatalError() }
}
