import HostedRows
import InputDataUI
import FoundationUtils; import Colors
import PlatformServices
import LoomTelegram
import LoomUI
import TelegramCore
@testable import PeerInfoUI
import UITestSupport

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
    var context = LoomUIContext(theme: .light, localize: { $0 })
    context.libraries = context.libraries.merged(with: .init([LoomTelegramLibraries.ui]))
    context.libraries.implementAction("ui.publish") { values, call in call.ownerScreen?.onPublish?(values.first ?? .null) }
    return LoomUIEnvironment { context }
}

func testPage(_ size: CGSize = CGSize(width: 400, height: 600)) -> PeerInfoLoomPage {
    UITestBootstrap.install()
    let page = PeerInfoLoomPage(frame: CGRect(origin: .zero, size: size))
    page.attach(environment: testLightEnvironment(), account: NSObject())
    return page
}

func testUser(id: Int64 = 1, firstName: String? = "User", lastName: String? = nil, username: String? = nil,
              phone: String? = nil, botInfo: BotUserInfo? = nil, flags: UserInfoFlags = [],
              nameColor: PeerColor? = nil, profileColor: PeerNameColor? = nil) -> TelegramUser {
    TelegramUser(
        id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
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
        id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
        accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0,
        participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: flags, restrictionInfo: nil, adminRights: adminRights, bannedRights: nil, defaultBannedRights: defaultBans,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
    )
}

func testUserArgs(context: EntryTestContext = EntryTestContext(), peerId: EnginePeer.Id, state: UserInfoState = UserInfoState()) -> UserInfoArguments<EntryTestContext> {
    UserInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
}

func testGroupArgs(context: EntryTestContext = EntryTestContext(), peerId: EnginePeer.Id, state: PeerInfoManagedState = PeerInfoManagedState(), navigation: LoomNavigationHost? = nil) -> GroupInfoArguments<EntryTestContext> {
    GroupInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { navigation }, mediaController: { nil })
}

func testChannelArgs(context: EntryTestContext = EntryTestContext(), peerId: EnginePeer.Id, state: PeerInfoManagedState = PeerInfoManagedState()) -> ChannelInfoArguments<EntryTestContext> {
    ChannelInfoArguments(context: context, peerId: peerId, state: state, pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
}

class EntryTestContext: TestAccountContext {
    var clock: Int32 = 1_800_000_000
    private let stored: Account?
    init(window: PlatformWindow? = nil, fixturePeerId: EnginePeer.Id? = nil, account: Account? = nil) { stored = account; super.init(peerId: fixturePeerId ?? account?.peerId, window: window, strict: account == nil) }
    override var account: Account { stored! }
    override var engine: TelegramEngine { TelegramEngine(account: account) }
    override var timestamp: Int32 { clock }
    override var meUrlPrefix: String { "https://t.me/" }
}
