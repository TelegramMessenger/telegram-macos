import AppWiring
@testable import ChatListUI
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomNavigation
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramScreenBackend
@testable import TelegramStart
import TelegramUtils
import ThemeTestSupport
import XCTest

final class CommunityPageTests: AccountPageTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString), window = PortableWindow(size: TelegramStart.size)
    private static let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_002)), bob = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003))
    private static let topics = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_302))
    private static var context: StartContext?, libraries: StartLibraries?, pages: LoomNavigationHost?, account: Disposable?, logger: Logger?, problem = "the account is not open"

    override class func setUp() {
        StartTheme.install()
        LoomPictureBackends.current = LoomPictureBackends.current ?? BlankInkBackend()
        TelegramPeerAvatars.install()
        installChatListActions()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let opened = try StartFolder(folder.appendingPathComponent("root"), warn: { _ in })
            let shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true), accounts = shared.openAccounts!
            logger = .shared
            let libraries = StartLibraries(shared, window: window), environment = LoomUIEnvironment { libraries.context() }, subscriptions = DisposableSet()
            InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
            subscriptions.add(accounts.signIns.start(next: { request in
                if let account = request?.account { OfflineAccountSeed.run(folder.path, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.path) }
            }))
            subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { state in
                context = context ?? state.primary.map { StartContext($0, shared: shared, window: window, environment: environment) }
            }))
            let pages = LoomNavigationHost(LoomScreenHost(frame: .zero), window), main = LoomScreenHost(frame: .zero)
            (self.libraries, self.pages, account) = (libraries, pages, subscriptions)
            accounts.start()
            _ = wait { context != nil }
            context?.bindings = AccountContextBindings(rootNavigation: { pages }, mainController: { main })
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        LoomModals.closeAll(in: window)
        context?.cleanup()
        account?.dispose()
        (context, libraries, pages, account) = (nil, nil, nil, nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func key(_ id: PeerId) -> Value { .string(String(id.toInt64())) }

    private func community(_ flags: TelegramCommunityFlags, chats: [PeerId], requests: Int32? = nil) throws -> LoomScreenController {
        let context = try XCTUnwrap(Self.context, Self.problem), id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_300))
        let forum = TelegramChannel(id: Self.topics, accessHash: nil, title: "Lab topics", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum], restrictionInfo: nil,
                                    adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                    emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let peers = try XCTUnwrap(value(context.account.postbox.transaction { transaction -> [PeerId: EnginePeer] in
            transaction.updatePeersInternal([forum]) { $1 }
            return chats.reduce(into: [:]) { $0[$1] = transaction.getPeer($1).map(EnginePeer.init) }
        }))
        let community = TelegramCommunity(id: id, accessHash: nil, title: "Lab town", photo: [], creationDate: 0, participationStatus: .member, flags: flags, collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        let links = CachedCommunityData(about: nil, photo: nil, linkedPeers: chats.map { .init(peerId: $0, visible: true, canViewHistory: true) }, adminsCount: nil, pendingRequests: requests, peerStatusSettings: nil)
        AppActions.register(.featureCommunityViewSnapshot) { _, request in .single(CommunityViewSnapshot(community: request.0 == id ? community : nil, cachedData: links, peers: peers, memberCounts: [:], previews: [:])) }

        let page = try XCTUnwrap(LoomScreens.controller("chatlist.community", context: context, state: ["communityId": key(id)]) as? LoomScreenController)
        page.loadViewIfNeeded(CGRect(origin: .zero, size: TelegramStart.size))
        XCTAssertTrue(Self.wait { if case let .record(data)? = page.loomView?.runtime.value(of: "data") { data["items"]?.asList?.count == chats.count } else { false } })
        return page
    }

    private func opens(_ id: String, _ action: () throws -> Void) rethrows -> Bool {
        let usual = LoomScreenConfiguration.missingScreen
        var missing: String?
        LoomScreenConfiguration.missingScreen = { missing = $0 }
        defer { LoomScreenConfiguration.missingScreen = usual }
        try action()
        return Self.wait {
            let modal = LoomModals.controllers(in: Self.window).last as? LoomScreenModal
            modal?.close()
            return [missing, modal?.screen.screenId, (Self.pages?.controller as? LoomScreenController)?.screenId].contains(id)
        }
    }

    func testAnAdministratorOpensTheRequestsTheSettingsAndTheChoiceOfAChat() throws {
        let page = try community([.isCreator], chats: [Self.friend], requests: 2)
        XCTAssertTrue(try opens("community.requests") { try press("pending", in: page) })
        XCTAssertTrue(opens("community.edit") { page.handle("communityMenu", ["edit"]) })
        XCTAssertTrue(try opens("app.peer_picker") { try press("add", in: page) })
        XCTAssertTrue(opens("community.add") {
            page.handle("communityViewChatPicked", ["-1"])
            page.handle("communityViewChatPicked", [key(Self.bob)])
        })
    }

    func testTheListsOfACommunityAreAnsweredByItsPageThroughTheLibrary() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), topics = key(Self.topics)
        _ = value(context.account.postbox.transaction { $0.updatePreferencesEntry(key: PreferencesKeys.communitiesState) { _ in PreferencesEntry(CommunitiesState(communityIds: [Self.topics])) } })
        for (id, state, field) in [("community.intro", "targets", "ids"), ("community.admins", "info", "loading"), ("community.requests", "data", "loading")] {
            let page = try XCTUnwrap(id == "community.requests" ? LoomScreens.modal(id, context: context, state: ["communityId": topics])?.screen : LoomScreens.controller(id, context: context, state: ["communityId": topics, "peerId": topics]) as? LoomScreenController, id)
            page.loadViewIfNeeded(CGRect(origin: .zero, size: TelegramStart.size))
            XCTAssertTrue(Self.wait { if case let .record(data)? = page.loomView?.runtime.value(of: state) { (data[field] ?? []) != [] } else { false } }, id)
        }
    }

    func testTheChatsTheTopicsAndTheFoundMessagesOfACommunityOpen() throws {
        let page = try community([], chats: [Self.friend, Self.bob, Self.topics]), bob = key(Self.bob).text, context = try XCTUnwrap(Self.context)
        var log: [String] = []
        AppActions.register(.chatOpen) { _, chat in log.append("chat \(chat.location.peerId.toInt64())") }
        AppActions.register(.chatFocusMessage) { _, input in
            log.append("message \(input.1.messageId.id) in \(input.0.toInt64())")
            return true
        }
        AppActions.register(.chatFocusOrInvokeTopic) { _, input in
            log.append("topic \(input.1) at \(input.3?.id ?? 0)\(input.4.map { " \($0)" } ?? "")")
            return true
        }
        AppActions.register(.chatShowHashtagSearchMessages) { _, input in log.append("\(input.0) \(input.1)") }

        page.handle("open", [key(Self.bob)])
        page.set("matches", ["peers": [], "messages": [["id": key(Self.bob), "namespace": 0, "message": 901, "isForum": false, "threadId": 5], ["id": key(Self.bob), "namespace": 0, "message": 902, "isForum": true, "threadId": 5]],
                             "loading": false, "completed": true])
        for id in [901, 902] { page.handle("searchResult", [.string("message-\(bob)-0-\(id)")]) }
        XCTAssertEqual(log, ["chat " + bob, "message 901 in " + bob, "topic 5 at 902"])

        _ = value(context.account.postbox.transaction { [post = message(902, in: Self.topics, thread: PeerId(5), "", at: 1)] in _ = $0.addMessages([post], location: .UpperHistoryBlock) })
        execute(inapp: .followResolvedName(link: "", username: "_private_7770302", postId: 902, forceProfile: false, context: context, action: .openMedia(75), callback: { _, _, _, _ in }), window: Self.window)
        XCTAssertTrue(Self.wait { log.last == "topic 5 at 902 openMedia(Optional(75))" })

        page.handle("open", [key(Self.topics)])
        XCTAssertTrue(Self.wait { chatListBinding(Self.pages?.controller)?.mode == .forum(Self.topics, true, false) })

        page.handle("globalSearch", ["#lab", "", true])
        for (filter, entry) in [("publicPosts", "lab false"), ("myMessages", "lab true")] {
            page.handle("searchFilter", [.string(filter)])
            XCTAssertTrue(Self.wait {
                page.handle("showTaggedMessages")
                return log.last == entry
            })
        }
    }

    func testTheMenusOfTheChatsOfACommunityAct() throws {
        let page = try community([], chats: [Self.friend, Self.bob]), choice: Value = ["openInWindow"]
        var windows: [PeerId] = []
        AppActions.register(.chatListOpenPeerInNewWindow) { _, id in windows.append(id) }
        func opensAWindow(for chat: PeerId) -> Bool {
            Self.wait {
                guard windows.last != chat else { return true }
                page.handle("rowMenuHover", [choice])
                XCTAssertNotEqual(windows.last, chat)
                page.handle("rowMenuPick", [choice])
                return false
            }
        }
        page.set("matches", ["peers": [["id": key(Self.bob), "title": "Bob Marley"]], "messages": [], "loading": false, "completed": true])
        page.handle("menu", [key(Self.friend)])
        XCTAssertTrue(opensAWindow(for: Self.friend))
        page.handle("searchMenu", [.string("peer-" + key(Self.bob).text)])
        XCTAssertTrue(opensAWindow(for: Self.bob))
        XCTAssertEqual(value(try XCTUnwrap(Self.context).engine.peers.recentlySearchedPeers())?.map(\.peer.peerId), [Self.bob])
    }
}
