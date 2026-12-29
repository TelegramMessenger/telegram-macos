import BuildConfig
import ColorPalette
import HostedRows
import InAppSettings
import InputDataUI
import LoomCore
import FoundationUtils; import Colors
import PlatformServices
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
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
    LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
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

enum PeerInfoEditPageRuntime {
    static func make(_ document: Document, record: Value, editing: PeerInfoEditEditing?, environment: LoomEnvironment? = nil, width: CGFloat = 380) -> LoomRustSession {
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
        let runtime = LoomRustSession(document: document, environment: environment, initialState: ["rows": rows], libraries: libraries, trust: .app)
        _ = runtime.handle("updateEdit", [.record(["cards": .list([.record(edit)])])])
        runtime.activateSources()
        _ = runtime.flush()
        runtime.root.forEachDescendant { list in
            if list.isLazy { for index in 0 ..< list.rowCount { _ = runtime.realize(list, row: index) } }
        }
        return runtime
    }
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
