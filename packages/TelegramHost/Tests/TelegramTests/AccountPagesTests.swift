import ChatHistoryModel
@testable import ChatInputPanel
@testable import ChatListUI
import ChatModeTypes
@testable import ChatUI
@testable import FeatureScreensUI
import Foundation
import HiddenChats
@testable import InAppSettings
import InputDataUI
import LockdownMode
import LoomApp; import LoomCore
import LoomNavigation
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
@testable import TelegramStart
import TelegramTheme
import ThemeSettings
import ThemeTestSupport
import XCTest

class ShownWindows: LoomWindowPresenter {
    private(set) var shown: [LoomPresentedWindow] = [], carried: [LoomPresentedWindow] = [], frame = CGRect.zero
    private(set) weak var raised: LoomPresentedWindow?
    var opened: [LoomPresentedWindow] = []
    func present(_ window: LoomPresentedWindow) {
        if !opened.contains(where: { $0 === window }) { opened.append(window) }
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
        frame = window.frame
    }

    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func activate(_ window: LoomPresentedWindow) { raised = window }
    func place(_: LoomPresentedWindow, _: CGRect) {}
    func setFullScreen(_: LoomPresentedWindow, _: Bool) {}
    func hidesInTray(_ window: LoomPresentedWindow) -> Bool { !shown.contains { $0 === window } }
    func drag(_ window: LoomPresentedWindow) { carried.append(window) }
}

extension XCTestCase {
    static func settles(_ isReady: () -> Bool) -> Bool {
        wait {
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            return isReady()
        }
    }

    func settles(_ isReady: () -> Bool) -> Bool { Self.settles(isReady) }
}

extension LoomScreenController { var loomView: LoomView? { platformView as? LoomView } }

func openOfflineAccount(in folder: URL, window: PortableWindow, prepare: (LoomUIEnvironment) -> Void = { _ in }) throws -> (context: StartContext?, libraries: StartLibraries, account: Disposable) {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let opened = try StartFolder(folder.appendingPathComponent("root"), warn: { _ in })
    let shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true), accounts = shared.openAccounts!
    OfflineAccountsTestCase.loggers.append(.shared)
    let libraries = StartLibraries(shared, window: window), environment = LoomUIEnvironment { libraries.context() }, subscriptions = DisposableSet()
    var context: StartContext?
    prepare(environment)
    subscriptions.add(accounts.signIns.start(next: { request in
        if let account = request?.account { OfflineAccountSeed.run(folder.path, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.path) }
    }))
    subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { state in
        context = context ?? state.primary.map { StartContext($0, shared: shared, window: window, environment: environment) }
    }))
    accounts.start()
    _ = XCTestCase.settles { context != nil }
    return (context, libraries, subscriptions)
}

class AccountPageTestCase: XCTestCase {
    static func wait(until isReady: () -> Bool) -> Bool { settles(isReady) }

    func press(_ id: String, in page: LoomScreenController) throws {
        let view = try XCTUnwrap(page.loomView)
        XCTAssertTrue(Self.wait { view.element(id: id) != nil })
        let row = try XCTUnwrap(view.element(id: id))
        var target = row.style.onTap == nil ? nil : row
        row.forEachDescendant { if target == nil, $0.style.onTap != nil { target = $0 } }
        view.runtime.perform(action: try XCTUnwrap(target?.style.onTap), on: target)
    }

    func message(_ id: Int32, in chat: EnginePeer.Id, thread: EnginePeer.Id? = nil, _ text: String, at timestamp: Int32, flags: EngineTestStoreMessageFlags = [], media: [EngineRawMedia] = []) -> EngineTestStoreMessage {
        EngineTestStoreMessage(id: EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread?.toInt64(), timestamp: timestamp, flags: flags, tags: [], globalTags: [],
                     localTags: [], forwardInfo: nil, authorId: thread ?? chat, text: text, attributes: [], media: media)
    }
}

final class AccountPagesTests: AccountPageTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
    private static let me = peerId(Namespaces.Peer.CloudUser, 7_770_001), alice = peerId(Namespaces.Peer.CloudUser, 7_770_002), bob = peerId(Namespaces.Peer.CloudUser, 7_770_003)
    private static let group = peerId(Namespaces.Peer.CloudGroup, 7_770_100), channel = peerId(Namespaces.Peer.CloudChannel, 7_770_200), town = peerId(Namespaces.Peer.CloudChannel, 7_770_300)
    private static let lab: ChatListFilter = {
        var chats = ChatListFilterIncludePeers()
        chats.setPeers([group, bob])
        return .filter(id: 15, title: ChatFolderTitle(text: "Lab", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: true, hasSharedLinks: true, categories: [], excludeMuted: false, excludeRead: false,
                                                                                                                                         excludeArchived: false, includePeers: chats, excludePeers: [], color: nil))
    }()
    private static var usual: PlatformServicing!, start: TelegramStart!, problem = "the chats are not open", shown: [ObjectIdentifier: Int] = [:]

    private static func peerId(_ namespace: EnginePeer.Id.Namespace, _ id: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(id)) }

    private var context: StartContext { get throws { try XCTUnwrap(StartContext.current, Self.problem) } }

    override class func setUp() {
        usual = Platform.current
        Platform.install(Platform.headless())
        LoomPictureBackends.current = BlankInkBackend()
        ViewControllerLifecycleHooks.didAppear = { shown[ObjectIdentifier($0), default: 0] += 1 }
        ViewControllerLifecycleHooks.didDisappear = { shown[ObjectIdentifier($0), default: 0] -= 1 }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size, isDark: false, warn: { problem = $0 })
            OfflineAccountsTestCase.loggers.append(.shared)
            start.start(sample: folder.path)
            _ = wait { StartContext.current?.panes != nil }
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        start?.finish()
        (ViewControllerLifecycleHooks.didAppear, ViewControllerLifecycleHooks.didDisappear) = (nil, nil)
        if let usual { Platform.install(usual) }
        temporaryMediaFolder = NSTemporaryDirectory()
        try? FileManager.default.removeItem(at: folder)
    }

    override func tearDown() {
        if let start = Self.start { LoomModals.closeAll(in: start.window) }
    }

    func testTheSpeechAndNetworkDocumentsAreAnsweredByTheirPageThroughTheLibrary() throws {
        for (id, name) in [("settings.transcription", "models"), ("settings.network_usage", "data")] {
            let page = try page(id)
            XCTAssertTrue(Self.wait { field("ready", value(name, in: page)) == true }, id)
        }
    }

    private func finish<T>(_ signal: Signal<T, NoError>) {
        var isFinished = false
        let work = (signal |> deliverOnMainQueue).start(completed: { isFinished = true })
        defer { work.dispose() }
        XCTAssertTrue(Self.wait { isFinished })
    }

    private func edit(_ change: @escaping (EngineTestTransaction) -> Void) throws { finish(try context.engine.messages.debugApplySampleUpdates(change)) }

    private func hide(_ chats: [EnginePeer.Id]) throws {
        let account = try context.account
        finish(HiddenChatsStorage.update(engine: TelegramEngine(account: account), userId: account.peerId) { _ in HiddenChatsSettings(peerIds: chats) })
    }

    private func page(_ id: String, state: [String: Value] = [:], native: [String: Any] = [:]) throws -> LoomScreenController {
        let host = LoomScreens.controller(id, context: try context, state: state, native: native), page = try XCTUnwrap((host as? LoomScreenModal)?.screen ?? host as? LoomScreenController)
        addTeardownBlock { withExtendedLifetime(host) {} }
        page.loadViewIfNeeded(CGRect(origin: .zero, size: TelegramStart.size))
        return page
    }

    func testTheAffiliatePagesAnswerTheirDocumentsThroughTheLibrary() throws {
        let me = try context.account.peerId, bot = Self.peerId(Namespaces.Peer.CloudUser, 7_770_002)
        try edit { $0.updatePeerCachedData(peerIds: [bot]) { _, data in ((data as? CachedUserData) ?? CachedUserData()).withUpdatedStarRefProgram(TelegramStarRefProgram(botId: bot, commissionPermille: 100, durationMonths: 3, endDate: nil, dailyRevenuePerUser: nil)) } }
        for (id, name, key) in [("affiliate.programs", "source", "connected"), ("affiliate.start", "source", "program"), ("affiliate.program", "preview", "bot")] {
            let page = try page(id, state: ["peerId": .string(text(me)), "botId": .string(text(bot))])
            XCTAssertTrue(Self.wait { field(key, value(name, in: page)) != nil }, id)
        }
    }

    func testTheFormForTheNameOfThisDeviceKnowsIt() throws {
        install(Self.usual)
        let name = Platform.current.application.deviceModelName
        XCTAssertFalse(name.isEmpty)
        XCTAssertEqual(try value("systemName", in: page("sessions.renamedevice"))?.asString, name)
    }

    private func opened(_ id: String) throws -> LoomScreenController {
        var page: LoomScreenController?
        _ = Self.wait {
            let cards = LoomModals.controllers(in: Self.start.window).compactMap { ($0 as? LoomScreenModal)?.screen }
            page = (cards + [(Self.start.window.rootController as? LoomNavigationHost)?.controller as? LoomScreenController].compactMap { $0 }).last { $0.screenId == id }
            return page != nil
        }
        return try XCTUnwrap(page, "\(id): \(Self.problem)")
    }

    private func text(_ id: EnginePeer.Id) -> String { String(id.toInt64()) }
    private func value(_ name: String, in page: LoomScreenController) -> Value? { page.loomView?.runtime.value(of: name) }
    private func field(_ name: String, _ record: Value?) -> Value? {
        guard case let .record(fields)? = record else { return nil }
        return fields[name]
    }
    private func texts(_ list: String, _ key: String, in page: LoomScreenController) -> [String] { (field(list, value("data", in: page))?.asList ?? []).map { field(key, $0)?.text ?? "" } }

    private func file(_ id: Int64, _ name: String) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id, size: 4), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: "text/plain", size: 4, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    private func link(_ name: String) -> ExportedChatFolderLink { ExportedChatFolderLink(title: name, link: "https://t.me/addlist/" + name, peerIds: [Self.group], isRevoked: false) }

    func testTheDownloadsPageListsTheFilesFindsOneRemovesItAndClearsTheList() throws {
        let resources = try context.engine.resources, names = ["Travel plan.txt", "Lab notes.txt"], query = ValuePromise("", ignoreRepeated: true)
        let files = names.enumerated().map { file(9_301 + Int64($0), $1) }
        for file in files { resources.storeResourceData(id: EngineMediaResource.Id(file.resource.id), data: Data("text".utf8), synchronous: true) }
        let messages = files.enumerated().map { message(901 + Int32($0), in: Self.bob, "", at: 1_700_000_000 + Int32($0), media: [$1]) }
        try edit { _ = $0.addMessages(messages, location: .UpperHistoryBlock) }
        for (file, stored) in zip(files, messages) {
            guard case let .Id(id) = stored.id else { continue }
            finish(resources.addRecentDownloadItem(RecentDownloadItem(messageId: id, resourceId: file.resource.id.stringRepresentation, timestamp: stored.timestamp, isSeen: false)))
        }

        let page = try page("chatlist.downloads", native: ["search": query.get()])
        XCTAssertTrue(Self.wait { texts("recent", "status", in: page) == ["local", "local"] })
        XCTAssertEqual(Set(texts("recent", "fileName", in: page)), Set(names))
        let ids = Dictionary(uniqueKeysWithValues: zip(texts("recent", "fileName", in: page), texts("recent", "id", in: page)))
        let plan = try XCTUnwrap(ids[names[0]]), notes = try XCTUnwrap(ids[names[1]])
        XCTAssertTrue(Self.wait { page.loomView?.element(id: plan) != nil && page.loomView?.element(id: notes) != nil })
        XCTAssertEqual(value(resources.recentDownloadItems() |> filter { $0.allSatisfy(\.isSeen) })?.count, 2)

        query.set("tra")
        XCTAssertTrue(Self.wait { page.loomView?.element(id: notes) == nil })
        XCTAssertNotNil(page.loomView?.element(id: plan))
        query.set("")
        XCTAssertTrue(Self.wait { page.loomView?.element(id: notes) != nil })

        let ask = LoomAsk.presentProvider
        var questions = 0
        defer { LoomAsk.presentProvider = ask }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in questions += 1; reply(["ok": true]) }
        page.set("menuFor", .string(notes))
        XCTAssertTrue(page.handle("rowMenu", ["delete"]))
        XCTAssertTrue(Self.wait { texts("recent", "id", in: page) == [plan] } && questions == 1)
        XCTAssertNil(resources.completedResourceStoragePath(id: EngineMediaResource.Id(files[1].resource.id)))
        XCTAssertNotNil(resources.completedResourceStoragePath(id: EngineMediaResource.Id(files[0].resource.id)))

        try press("recentHeader", in: page)
        XCTAssertTrue(Self.wait { texts("recent", "id", in: page).isEmpty })
        XCTAssertNotNil(resources.completedResourceStoragePath(id: EngineMediaResource.Id(files[0].resource.id)))
    }

    func testClearingTheCacheKeepsAFileThatWasNotSentYet() throws {
        let box = try context.account.postbox.mediaBox, cached = file(9_311, "Old.txt").resource, unsent = file(9_312, "New.txt"), song = file(9_313, "Song.mp3"), photo = LocalFileMediaResource(fileId: 9_314, size: 4)
        let picture = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 1), representations: [.init(dimensions: .init(width: 1, height: 1), resource: photo, progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        try edit { [self] in _ = $0.addMessages([message(903, in: Self.group, "", at: 1_700_000_003, flags: [.Failed], media: [unsent])], location: .UpperHistoryBlock) }
        try edit { $0.setLocalStoryState(state: EngineCodableEntry(Stories.LocalState(items: [.init(target: .myStories, stableId: 1, timestamp: 0, media: picture, mediaAreas: [], text: "", entities: [], embeddedStickers: [], pin: false, privacy: .init(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86_400, randomId: 1, forwardInfo: nil, folders: [], music: song, uploadInfo: nil, price: nil)]))) }
        for native in [[:], ["peerId": Self.group]] as [[String: Any]] {
            for id in [cached.id, unsent.resource.id, song.resource.id, photo.id] {
                box.storeResourceData(id, data: Data("text".utf8), synchronous: true)
                box.storageBox.batchAdd(items: [(.init(peerId: Self.group.toInt64(), messageNamespace: 0, messageId: 903), Data(id.stringRepresentation.utf8), MediaResourceUserContentType.file.rawValue, 4)])
            }
            let page = try page("storage.usage", native: native)
            XCTAssertTrue(Self.wait { field("categories", value("data", in: page)) == [["id": "files", "bytes": 4]] })
            for step in ["clearAll", "clearAllConfirmed"] { XCTAssertTrue(page.handle(step)) }
            XCTAssertTrue(Self.wait { box.completedResourcePath(cached) == nil })
            XCTAssertTrue([unsent.resource, song.resource, photo].allSatisfy { box.completedResourcePath($0) != nil })
        }
        try edit { $0.setLocalStoryState(state: nil) }
    }

    func testThePageOfSavedMessagesShowsItsChatsWithoutTheHiddenOnes() throws {
        let me = try context.account.peerId, chats = [Self.alice, Self.bob], words = ["The recipe", "A song"]
        let messages = chats.indices.map { message(911 + Int32($0), in: me, thread: chats[$0], words[$0], at: 1_700_000_100 + Int32($0)) }
        try edit {
            _ = $0.addMessages(messages, location: .UpperHistoryBlock)
            $0.setPeerThreadCombinedState(peerId: me, state: EngineTestStoredPeerThreadCombinedState(data: EngineCodableEntry(data: Data()), validIndexBoundary: .init(timestamp: 1, threadId: 1, messageId: 1)))
        }
        let page = try page("chatlist.savedpeers")
        func shows(_ key: String, _ values: [String]) -> Bool { Self.wait { texts("items", key, in: page).reversed() == values } }
        XCTAssertTrue(shows("title", ["Bob Marley", "Alice Cooper"]))
        XCTAssertTrue(shows("text", ["A song", "The recipe"]))
        XCTAssertTrue(shows("pinned", ["false", "false"]))

        try edit { $0.setPeerPinnedThreads(peerId: me, threadIds: [Self.alice.toInt64()]) }
        XCTAssertTrue(shows("title", ["Alice Cooper", "Bob Marley"]))
        XCTAssertTrue(shows("pinned", ["true", "false"]))

        try hide([Self.alice])
        XCTAssertTrue(shows("title", ["Bob Marley"]))
        try hide([])
        XCTAssertTrue(shows("title", ["Alice Cooper", "Bob Marley"]))
    }

    private func storeTown(_ rights: TelegramChatAdminRightsFlags? = nil) throws {
        let community = TelegramCommunity(id: Self.town, accessHash: nil, title: "Lab town", photo: [], creationDate: 0, participationStatus: .member, flags: rights == nil ? [.isCreator] : [], collapsedInDialogs: nil, adminRights: rights.map { .init(rights: $0) }, defaultBannedRights: nil)
        let links = CachedCommunityData(about: nil, photo: nil, linkedPeers: [Self.alice, Self.bob].map { .init(peerId: $0, visible: true, canViewHistory: true) }, adminsCount: nil, pendingRequests: nil, peerStatusSettings: nil)
        try edit {
            $0.updatePeersInternal([community]) { $1 }
            $0.updatePeerCachedData(peerIds: [Self.town]) { _, _ in links }
        }
    }

    func testACommunityOpensWithItsChatsAndLeavesOutTheHiddenOnes() throws {
        try storeTown()
        AppActions.perform(.featureShowCommunityView, try context, Self.town)
        let profile = try opened("community.view")
        XCTAssertTrue(Self.wait { (field("chats", value("community", in: profile))?.asList ?? []).map { field("title", $0)?.text ?? "" }.sorted() == ["Alice Cooper", "Bob Marley"] })
        XCTAssertEqual(value("canAddChats", in: profile), true)

        let page = try page("chatlist.community", state: ["communityId": .string(text(Self.town))])
        XCTAssertTrue(Self.wait { texts("items", "title", in: page).sorted() == ["Alice Cooper", "Bob Marley"] })
        XCTAssertEqual(field("title", value("data", in: page)), "Lab town")
        XCTAssertEqual(field("isCreator", value("data", in: page)), true)

        try hide([Self.alice])
        XCTAssertTrue(Self.wait { texts("items", "title", in: page) == ["Bob Marley"] })
        try hide([])
        XCTAssertTrue(Self.wait { texts("items", "title", in: page).count == 2 })
    }

    func testTheSettingsOfACommunityListItsChatsAndOfferAnother() throws {
        try storeTown()
        let page = try page("community.edit", state: ["communityId": .string(text(Self.town))])
        func links() -> [String] { (field("links", field("cached", value("data", in: page)))?.asList ?? []).map { field("id", $0)?.text ?? "" }.sorted() }
        XCTAssertTrue(Self.wait { links() == [text(Self.alice), text(Self.bob)].sorted() })
        XCTAssertEqual(field("title", field("community", value("data", in: page))), "Lab town")
        XCTAssertEqual(field("upload", value("data", in: page)), .null)

        try press("add_chat", in: page)
        _ = try opened("app.peer_picker")

        try hide([Self.town])
        XCTAssertTrue(Self.wait { value("data", in: page) == .null })
        try hide([])
        XCTAssertTrue(Self.wait { links().count == 2 })
        let admins = try self.page("community.admins", state: ["communityId": .string(text(Self.town))])
        XCTAssertTrue(Self.wait { field("canAdd", value("info", in: admins)) == true })
        try storeTown(.canChangeInfo)
        XCTAssertTrue(Self.wait { field("canAdd", value("info", in: admins)) == false })
    }

    func testThePageOfASharedFolderListsItsLinksAndStopsAtTheLimit() throws {
        let links = ["one", "two", "three"].map(link), page = try page("folder.sharing", native: ["content": JoinCloudFolderMode.sharedLinks(filter: Self.lab, links: links)])
        func names() -> [String] { (value("invitations", in: page)?.asList ?? []).map { field("title", $0)?.text ?? "" } }
        XCTAssertTrue(Self.wait { names() == ["one", "two", "three"] })
        try press("createLink", in: page)
        XCTAssertEqual(field("kind", value("limit", in: try opened("premium.limit"))), "community_invites")

        let shared = try XCTUnwrap(LoomCall(origin: page.loomView) { _, _ in }.host() as SharedFolderBinding?)
        XCTAssertEqual(shared.link("two"), links[1])
        XCTAssertEqual(value(shared.limits(["two"]))?.limitInvites, false)
        shared.change("two", nil)
        XCTAssertTrue(Self.wait { names() == ["one", "three"] })
    }

    func testAFolderOfALinkShowsItsChatsAndOpensInTheChatList() throws {
        let context = try context, members = CachedGroupParticipants(participants: [.creator(id: Self.me, rank: nil)] + [Self.alice, Self.bob].map { .member(id: $0, invitedBy: Self.me, invitedAt: 1, rank: nil) }, version: 1)
        finish(context.engine.peers.updateChatListFiltersInteractively { _ in [.allChats, Self.lab] })
        try edit { $0.updatePeerCachedData(peerIds: [Self.group]) { _, _ in CachedGroupData().withUpdatedParticipants(members) } }
        let group = try XCTUnwrap(value(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: Self.group))) ?? nil)
        let content = ChatFolderLinkContents(localFilterId: nil, title: ChatFolderTitle(text: "Lab", entities: [], enableAnimations: false), peers: [group], alreadyMemberPeerIds: [], memberCounts: [:])
        let page = try page("folder.sharing", native: ["content": JoinCloudFolderMode.join(slug: "lab", content: content)])
        XCTAssertTrue(Self.wait { field(text(Self.group), value("counts", in: page)) == 3 })
        let shared = try XCTUnwrap(LoomCall(origin: page.loomView) { _, _ in }.host() as SharedFolderBinding?)
        guard case let .join(slug, _) = shared.content else { return XCTFail() }
        XCTAssertEqual(slug, "lab")

        let list = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())).chatList
        XCTAssertTrue(Self.wait { list.filterValue.tabs.contains(Self.lab) })
        XCTAssertTrue(page.handle("joined", [["name": "Lab", "joinedCount": 0, "folderId": 15]]))
        XCTAssertTrue(Self.wait { list.filterValue.filter == Self.lab })
    }

    func testThePageOfAFolderLinkKnowsWhichChatsCanBeShared() throws {
        let new = link("new")
        var updates: [(ExportedChatFolderLink, ExportedChatFolderLink?)] = []
        let page = try page("folder.sharelink", native: ["filter": Self.lab, "link": link("one"), "updated": { updates.append(($0, $1)) }])
        XCTAssertTrue(Self.wait { texts("peers", "id", in: page) == [Self.group, Self.bob].map(text) })
        XCTAssertEqual(texts("peers", "eligible", in: page), ["true", "false"])

        let binding = try XCTUnwrap(LoomCall(origin: page.loomView) { _, _ in }.host() as FolderLinkBinding?)
        XCTAssertEqual(binding.id, 15)
        binding.saved = new
        binding.finish("saved")
        binding.deleted = true
        binding.finish("deleted")
        XCTAssertEqual(updates.map(\.1), [new, nil])
    }

    func testTheProfilePagesAreAnsweredThroughTheLibrary() throws {
        for (id, peer, state) in [("peerinfo.prehistory", Self.channel, "history"), ("profile.groupsincommon", Self.bob, "data")] {
            let page = try page(id, state: ["peerId": .string(text(peer))])
            XCTAssertTrue(Self.wait { if case .record? = value(state, in: page) { true } else { false } }, id)
        }
    }

    func testTheProxyPageListsTheSavedServer() throws {
        let page = try page("proxy.list")
        XCTAssertTrue(Self.wait { if case let .record(known)? = value("known", in: page) { known["saved"]?.asList?.count == 1 } else { false } })
    }

    func testTheMenuOfTheSettingsTabTurnsDarkModeOn() throws {
        let context = try context, manager = context.sharedContext.accountManager, shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController()))
        finish(updateAutoNightSettingsInteractively(accountManager: manager) { $0.with(\.systemBased, false).with(\.schedule, nil) })
        let wasDark = theme.colors.isDark
        shell.performSettingsAction("toggleDark")
        XCTAssertTrue(Self.wait { value(themeSettingsView(accountManager: manager))?.defaultIsDark == !wasDark })
    }

    func testASkinWithoutTabsLeavesTheSettingsTabForTheChats() throws {
        let context = try context, shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())), split = LoomSkinHost.split
        defer { LoomSkinHost.split = split; NotificationCenter.default.post(name: LoomSkinHost.changed, object: nil) }
        shell.tabController.select(index: shell.settingsIndex)
        LoomSkinHost.split = LoomRecord(["navigationTabHeight": .int(0)])
        NotificationCenter.default.post(name: LoomSkinHost.changed, object: nil)
        XCTAssertTrue(shell.tabController.tabBarHidden && shell.tabController.current === shell.navigation)
    }

    func testTheTitleBarTakesTheColourOfTheSkin() throws {
        let window = Self.start.window, bar = LoomSkinHost.titlebar, day = LoomColor(red: 1, green: 0, blue: 0, alpha: 1), night = LoomColor(red: 0, green: 0, blue: 1, alpha: 1)
        func wear(_ look: (text: String, day: LoomColor?, night: LoomColor?, unread: Bool)?) {
            LoomSkinHost.titlebar = look
            NotificationCenter.default.post(name: LoomSkinHost.changed, object: nil)
        }
        defer { wear(bar) }
        wear(("Telegram", day, night, true))
        XCTAssertTrue(Self.wait { window.root.backgroundColor == (theme.colors.isDark ? night : day) })
        wear(nil)
        XCTAssertTrue(Self.wait { window.root.backgroundColor == theme.colors.background.cgColor })
    }

    func testTheListKeepsTheWidthAPersonGaveItInALookWithAWidthOfItsOwn() throws {
        let context = try context, window = Self.start.window, shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())), split = LoomSkinHost.split
        func wear(_ look: LoomRecord?) {
            LoomSkinHost.split = look
            NotificationCenter.default.post(name: LoomSkinHost.changed, object: nil)
        }
        defer { DeviceSettings.store.set(Double?.none, for: "kLeftColumnWidth"); wear(split); window.setFrame(CGRect(origin: .zero, size: TelegramStart.size), display: true) }
        wear(LoomRecord(["sidebarWidth": .int(328)]))
        for (width, layout, list) in [(TelegramStart.size.width, .dual, 328), (500, .single, nil), (TelegramStart.size.width, .dual, 460)] as [(CGFloat, LoomSplitState, CGFloat?)] {
            window.setFrame(CGRect(x: 0, y: 0, width: width, height: 600), display: true)
            XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return context.layout == layout && (list == nil || shell.bounds.width == list) }, "\(context.layout) \(shell.bounds.width)")
            DeviceSettings.updateLeftColumnWidth(460)
        }
    }

    func testAnAdminOfAGroupOpensFromTheListOfAdmins() throws {
        let admins = CachedGroupParticipants(participants: [.creator(id: Self.me, rank: nil), .admin(id: Self.alice, invitedBy: Self.me, invitedAt: 1, rank: nil)], version: 1)
        try edit { $0.updatePeerCachedData(peerIds: [Self.group]) { _, _ in CachedGroupData().withUpdatedParticipants(admins) } }
        XCTAssertTrue(Self.start.open("channel.admins", state: ["peerId": .string(text(Self.group))]))
        let list = try opened("channel.admins")
        XCTAssertTrue(Self.wait { field("admins", value("data", in: list))?.asList?.count == 2 })
        XCTAssertTrue(list.handle("open", [.string(text(Self.alice))]))
        XCTAssertEqual(value("adminId", in: try opened("channel.admin")), .string(text(Self.alice)))
    }

    func testTheRecentActionsOfAChannelOpenFromTheListOfAdmins() throws {
        _ = try context
        XCTAssertTrue(Self.start.open("channel.admins", state: ["peerId": .string(text(Self.channel))]))
        XCTAssertTrue(try opened("channel.admins").handle("open", ["events"]))
        XCTAssertNotNil(try opened("channel.eventlog"))
    }

    func testReturnOpensTheMatchInTheContactsWindow() throws {
        let context = try context, window = Self.start.window, saved = LoomSkinHost.presentations
        defer { LoomSkinHost.presentations = saved }
        LoomSkinHost.presentations["contacts.list"] = ["kind": "modal"]
        let contacts = PeerListSession(context, isContacts: true, searchOptions: [.chats])
        XCTAssertTrue(LoomSkinHost.present("contacts.list", controller: contacts.makePage(), in: window))
        XCTAssertTrue(Self.wait { contacts.navigationController?.modal != nil && contacts.pane.listOverlay != nil })
        let list = try XCTUnwrap(contacts.pane.listOverlay?.view.subviews.compactMap { $0 as? LoomView }.first)
        contacts.pane.searchView.change(state: .Focus, false)
        contacts.pane.searchView.setString("Bob")
        XCTAssertTrue(Self.wait { list.runtime.value(of: "query") == "Bob" && field("items", list.runtime.value(of: "data"))?.asList?.count == 1 })
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: "\r", charactersIgnoringModifiers: "\r", keyPress: 36, location: .zero))
        XCTAssertTrue(Self.wait { context.openChatLocation?.peerId == Self.bob && !LoomModals.has(in: window) })
    }

    func testContactsTakeTheWidthOfTheListWhenTheyAreShown() throws {
        let context = try context, window = Self.start.window, shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())), contacts = shell.contacts
        func show(_ tab: LoomScreenHost) throws { shell.tabController.select(index: try XCTUnwrap(shell.tabController.index(of: tab))) }
        defer { window.setFrame(CGRect(origin: .zero, size: TelegramStart.size), display: true) }
        context.bindings.rootNavigation().close(animated: false)
        try show(contacts)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return contacts.frame.width == shell.bounds.width })
        try show(shell.navigation)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return contacts.view.superview == nil })
        let width = contacts.frame.width
        window.setFrame(CGRect(x: 0, y: 0, width: 420, height: 600), display: true)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return context.layout == .single && shell.navigation.frame.width == shell.bounds.width })
        XCTAssertEqual(contacts.frame.width, width)
        XCTAssertNotEqual(width, shell.bounds.width)
        try show(contacts)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return contacts.frame.size == shell.navigation.frame.size && contacts.controller.frame.width == shell.bounds.width }, "\(contacts.frame) \(shell.bounds)")
        try show(shell.navigation)
    }

    func testKeysGoToTheTabOnScreenAndANarrowWindowForgetsTheChatItLeft() throws {
        let context = try context, window = Self.start.window, pages = context.bindings.rootNavigation(), shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController()))
        let contacts = shell.contacts.controller, list = try XCTUnwrap(PeerListSession<StartContext>.binding(contacts))
        defer { window.setFrame(CGRect(origin: .zero, size: TelegramStart.size), display: true) }
        func type(_ key: UInt16, _ text: String = "") {
            window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: text, charactersIgnoringModifiers: text, keyPress: key, location: .zero))
        }
        pages.close(animated: false)
        XCTAssertTrue(Self.wait { shell.chatList.loomRows?.order.isEmpty == false })
        for (tab, typing) in [(shell.contacts, true), (shell.phoneCalls, false), (shell.contacts, false)] as [(LoomScreenHost, Bool)] {
            shell.tabController.select(index: try XCTUnwrap(shell.tabController.index(of: tab)))
            if typing { type(125); type(11, "b") } else { window.perform(shortcut: "global_search") }
            XCTAssertTrue(shell.chatList.loomRows?.highlightedKey == nil && [list, shell.chatList].map(\.pane.searchView.state) == (tab === shell.contacts ? [.Focus, .None] : [.None, .Focus]), "typing \(typing)")
            let field = tab === shell.contacts ? list.pane.searchView : shell.chatList.pane.searchView
            field.setString("an"); window.makeFirstResponder(nil); window.perform(shortcut: "global_search")
            XCTAssertTrue(field.query == "an" && field.input.map { window.focusTarget === $0 } == true && (tab !== shell.phoneCalls || Self.wait { field.isLoading }), "the caret and the spinner come back, typing \(typing)")
            [list, shell.chatList].forEach { $0.pane.searchView.change(state: .None, false) }
        }
        XCTAssertEqual((shell.chatPage as? LoomScreenController)?.appearanceAnimated, true)

        window.setFrame(CGRect(x: 0, y: 0, width: 380, height: 600), display: true)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return context.layout == .single })
        XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(Self.alice))]))
        XCTAssertTrue(Self.wait { !pages.isLocked && context.openChatLocation?.peerId == Self.alice })
        pages.back()
        XCTAssertTrue(Self.wait { !pages.isLocked && context.openChatLocation == nil })
        for isShown in [false, true] {
            if isShown { shell.showChatList() }
            type(125)
            XCTAssertEqual(shell.chatList.loomRows?.highlightedKey != nil, isShown)
        }
        let hadBackButton = Platform.hasBackButton
        Platform.hasBackButton = true
        defer { Platform.hasBackButton = hadBackButton }
        for isLeft in [true, false] {
            if isLeft { shell.showContacts() }
            type(53)
            XCTAssertTrue(shell.tabController.current === shell.navigation)
            XCTAssertEqual([list, shell.chatList].map(\.pane.searchView.state), [.None, .None])
        }
        XCTAssertEqual([contacts, shell.chatPage].map { Self.shown[ObjectIdentifier($0)] }, [0, 1])
    }

    func testARowIsSelectedBeforeTheChatOpens() throws {
        let context = try context, pages = context.bindings.rootNavigation()
        let shell = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController()))
        pages.gotoEmpty(false)
        defer { pages.gotoEmpty(false) }
        shell.showChatList()
        shell.navigation.gotoEmpty(false)
        shell.chatList.selectFilter(.allChats)
        let rows = try XCTUnwrap(shell.chatList.loomRows)
        for peer in [Self.group, Self.alice] {
            let prefix = "cp" + text(peer) + "."
            XCTAssertTrue(Self.wait { !pages.isLocked && rows.entries.keys.contains { $0.hasPrefix(prefix) } })
            let key = try XCTUnwrap(rows.entries.keys.first { $0.hasPrefix(prefix) })
            if peer == Self.alice {
                let shown = try XCTUnwrap(rows.selectedKey), page = try XCTUnwrap(pages.controller as? LoomScreenController)
                var answer: ((Bool) -> Void)?
                page.leavingQuestion = { _ in { answer = $0 } }
                rows.onOpen?(key)
                XCTAssertEqual(rows.selectedKey, key)
                try XCTUnwrap(answer)(false)
                XCTAssertEqual(rows.selectedKey, shown)
                XCTAssertEqual(context.openChatLocation?.peerId, Self.group)
                page.leavingQuestion = nil
                let enabled = LockdownMode.isEnabled, rule = LockdownMode.rule(for: .nonContactChats)
                defer {
                    LockdownMode.isEnabled = enabled
                    LockdownMode.setRule(rule, for: .nonContactChats)
                    try? edit { $0.replaceContactPeerIds([Self.alice, Self.bob]) }
                }
                try edit { $0.replaceContactPeerIds([Self.bob]) }
                LockdownMode.setRule(.ask, for: .nonContactChats)
                LockdownMode.isEnabled = true
                for _ in 0..<2 {
                    rows.onOpen?(key)
                    XCTAssertEqual(rows.selectedKey, key)
                    try press("close", in: opened("alerts.lockdown_confirm"))
                    XCTAssertTrue(Self.wait { !LoomModals.has(in: Self.start.window) && rows.selectedKey == shown })
                    XCTAssertEqual(context.openChatLocation?.peerId, Self.group)
                }
            }
            rows.onOpen?(key)
            XCTAssertEqual(rows.selectedKey, key)
            XCTAssertNotEqual(context.openChatLocation?.peerId, peer)
            XCTAssertTrue(Self.wait { !pages.isLocked && context.openChatLocation?.peerId == peer })
        }
        let shown = try XCTUnwrap(rows.selectedKey), keys = rows.order.filter(rows.isChatRow)
        XCTAssertGreaterThanOrEqual(keys.count, 3)
        let next = keys[(try XCTUnwrap(keys.firstIndex(of: shown)) + 1) % keys.count]
        guard case let .chatId(_, other, _)? = rows.entries[next]?.entry.stableId else { return XCTFail("Expected another chat after Alice") }
        let presenter = ShownWindows(), previous = LoomPresentedWindow.presenter
        LoomPresentedWindow.presenter = presenter
        defer { LoomPresentedWindow.presenter = previous }
        AppActions.perform(.chatListOpenPeerInNewWindow, context, other)
        let window = try XCTUnwrap(Self.start.app?.chats.context(peerId: other, accountId: context.account.id)?.hostWindow as? PortableWindow)
        defer { window.close() }
        XCTAssertTrue(Self.wait { window.isVisible })
        window.orderOut(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(shell.chatList.moveListSelection?(1, true), true)
        XCTAssertTrue(window.isVisible && window.isKeyWindow)
        XCTAssertEqual(rows.selectedKey, shown)
        XCTAssertEqual(context.openChatLocation?.peerId, Self.alice)
    }

    func testAFolderKeyShowsTheFolderInAWindowOfOneColumnAndKeepsTheChatBesideTheListOfTwo() throws {
        let context = try context, window = Self.start.window, list = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())).chatList
        defer { window.setFrame(CGRect(origin: .zero, size: TelegramStart.size), display: true) }
        finish(context.engine.peers.updateChatListFiltersInteractively { _ in [.allChats, Self.lab] })
        XCTAssertTrue(Self.wait { list.filterValue.tabs.contains(Self.lab) })
        for (width, layout, kept) in [(TelegramStart.size.width, LoomSplitState.dual, true), (380, .single, false)] {
            window.setFrame(CGRect(x: 0, y: 0, width: width, height: 600), display: true)
            XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return context.layout == layout })
            XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(Self.alice))]))
            XCTAssertTrue(Self.wait { context.openChatLocation?.peerId == Self.alice })
            list.openChat(1)
            XCTAssertTrue(Self.wait { list.filterValue.filter == Self.lab })
            XCTAssertFalse(Self.wait(1) { LoomHostMotion.advance(to: LoomHostMotion.now() + 1); return false })
            XCTAssertEqual(context.openChatLocation?.peerId, kept ? Self.alice : nil, "\(layout)")
            context.bindings.rootNavigation().close(animated: false)
        }
    }
    func testAChatRemovedWhileAWindowOfOneColumnShowsAChatOffersUndoInIt() throws {
        let context = try context, window = Self.start.window, removals = PendingChatRemovals.get(context), provider = LoomToast.presentProvider
        var notices: [ToastRequest] = [], closed = 0, hidden: Set<EnginePeer.Id> = []
        let watch = removals.hiddenPeerIds.start(next: { hidden = $0 })
        LoomToast.presentProvider = { request, _ in notices.append(request); return { closed += 1 } }
        defer { watch.dispose(); removals.undo(); LoomToast.presentProvider = provider; context.bindings.rootNavigation().close(animated: false); window.setFrame(CGRect(origin: .zero, size: TelegramStart.size), display: true) }
        window.setFrame(CGRect(x: 0, y: 0, width: 380, height: 600), display: true)
        XCTAssertTrue(Self.wait { window.root.layoutSubtreeIfNeeded(); return context.layout == .single })
        XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(Self.alice))]))
        XCTAssertTrue(Self.wait { context.openChatLocation?.peerId == Self.alice })
        removals.schedule(peerId: Self.group, text: "Chat deleted", commit: { .complete() })
        XCTAssertTrue(Self.wait(2) { notices.first?.text == "Chat deleted" }, "no notice with Undo while the chat list is out of sight")
        notices.first?.callback?("")
        XCTAssertTrue(Self.wait { hidden.isEmpty })
        removals.schedule(peerId: Self.channel, text: "Chat deleted", commit: { .complete() })
        XCTAssertTrue(Self.wait { notices.count == 2 })
        let shown = closed
        PeerListPane().cameIntoSight()
        XCTAssertEqual(closed, shown)
        context.bindings.rootNavigation().close(animated: false)
        XCTAssertTrue(Self.wait { closed > shown }, "back on the chat list only its own countdown stays")
        MainShellCore<StartContext>.owner(of: context.bindings.mainController())?.chatList.navigationController?.push(ChatListSession(context, modal: false, mode: .folder(.archive)).makePage(), false)
        removals.schedule(peerId: Self.bob, text: "Chat deleted", commit: { .complete() })
        XCTAssertFalse(Self.wait(1) { notices.count > 2 }, "the list in sight counts down itself, the one under it too")
    }
    func testAFileDroppedOnARowBehindAnOpenWindowGoesNowhereAndANoticeIsNotInItsWay() throws {
        let context = try context, window = Self.start.window, file = Self.folder.appendingPathComponent("plan.txt"), row = "cp" + text(Self.group) + "."
        let rows = try XCTUnwrap(MainShellCore<StartContext>.owner(of: context.bindings.mainController())?.chatList.loomRows)
        try Data("plan".utf8).write(to: file)
        XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(Self.alice))]))
        XCTAssertTrue(Self.wait { context.openChatLocation?.peerId == Self.alice && rows.entries.keys.contains { $0.hasPrefix(row) } })
        for isOpen in [true, false] {
            if isOpen { LoomScreens.present("boost.giveaway", context: context, native: ["peerId": Self.channel, "isGroup": false]) } else { LoomAppUI.toast("Notice", for: window) }
            XCTAssertTrue(Self.wait { LoomModals.has(in: window) })
            rows.onDrop?(try XCTUnwrap(rows.entries.keys.first { $0.hasPrefix(row) }), [file.path], "dropped")
            if isOpen { RunLoop.main.run(until: Date(timeIntervalSinceNow: 1)) }
            XCTAssertTrue(Self.wait { context.openChatLocation?.peerId == (isOpen ? Self.alice : Self.group) })
            LoomModals.closeAll(in: window)
        }
    }

    func testAnUnsentReplyOpensItsOriginalChat() throws {
        let context = try context, pages = context.bindings.rootNavigation(), me = context.account.peerId
        func current() -> ChatController<StartContext>? { ChatController<StartContext>.binding(pages.controller) }
        defer { pages.close(animated: false) }
        XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(me))]))
        for (from, to, number) in [(me, Self.alice, Int32(1)), (Self.alice, me, 5)] {
            guard Self.wait(5, until: { LoomHostMotion.advance(to: LoomHostMotion.now() + 1); return !pages.isLocked && current()?.isLoaded() == true && context.openChatLocation?.peerId == from }) else { return XCTFail("Expected chat \(from)") }
            let chat = try XCTUnwrap(current()).chatInteraction, id = EngineMessage.Id(peerId: to, namespace: Namespaces.Message.Cloud, id: number)
            var message: EngineRawMessage?
            finish(context.engine.chatMessages([id]) |> deliverOnMainQueue |> beforeNext { message = $0.first })
            let quote = to == me ? nil : EngineMessageReplyQuote(text: "everything", offset: 8, entities: [], media: nil)
            chat.setupReplyMessage(try XCTUnwrap(message), .init(messageId: id, quote: quote, innerSubject: nil))
            let panel = ChatInputAccessoryResolution(panel: "reply", state: chat.presentation, context: context, chatInteraction: chat)
            try XCTUnwrap(panel.tap)()
            XCTAssertTrue(Self.wait(5) { current()?.openingFocusTarget?.messageId == id && context.openChatLocation?.peerId == to })
            XCTAssertEqual(current()?.openingFocusTarget?.range, quote == nil ? nil : NSRange(location: 8, length: 10))
        }
    }

    func testForwardingToAnotherChatKeepsTheHiddenNamesAndAClosedPickerKeepsTheMessages() throws {
        let context = try context, pages = context.bindings.rootNavigation(), me = context.account.peerId
        var source: EngineRawMessage?
        try edit { source = $0.getTopPeerMessageId(peerId: Self.alice, namespace: Namespaces.Message.Cloud).flatMap($0.getMessage) }
        func messages(in peerId: EnginePeer.Id, _ namespace: EngineMessage.Id.Namespace = Namespaces.Message.Local) throws -> [EngineRawMessage] {
            var list: [EngineRawMessage] = []
            try edit { $0.withAllMessages(peerId: peerId, namespace: namespace) { list.append($0); return true } }
            return list
        }
        let message = try XCTUnwrap(source)
        for (targets, hides) in [([], true), ([Self.alice], true), ([Self.bob], true), ([Self.bob], false), ([me], true), ([Self.bob, Self.alice], true), ([me], false)] {
            let earlier = pages.controller
            XCTAssertTrue(Self.start.open("chat.screen", state: ["peerId": .string(text(Self.alice))]))
            XCTAssertTrue(Self.wait { pages.controller !== earlier && ChatController<StartContext>.binding(pages.controller).map { $0.chatInteraction.peerId == Self.alice && $0.isLoaded() && $0.chatInteraction.presentation.peer != nil } == true })
            let chat = try XCTUnwrap(ChatController<StartContext>.binding(pages.controller)).chatInteraction
            chat.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init(inputText: "note")).withUpdatedForwardMessageIds([message.id], options: .init()).withUpdatedForwardMessages([message]).withUpdatedHideSendersName(hides, saveTempValue: true).withUpdatedHideCaption(hides) } }
            let before = chat.presentation.interfaceState
            ChatInputAccessoryResolution(panel: "forward", state: chat.presentation, context: context, chatInteraction: chat).pick?("forward.another")
            let picker = try opened("share.modal"), share = try XCTUnwrap(picker.hosts.compactMap { $0 as? ShareHost }.first).share
            XCTAssertEqual(picker.meta["holdsInput"], .bool(true), "A close of the window asks the picker first")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            XCTAssertTrue(chat.presentation.interfaceState.isValueEqual(to: before))
            if !targets.isEmpty { finish(share.perform(to: targets, threadId: nil) |> `catch` { _ in .complete() }) }
            LoomModals.closeAll(in: Self.start.window)
            let shown = targets.count == 1 && targets != [me] ? targets[0] : Self.alice, label = "\(targets) \(hides)"
            XCTAssertTrue(Self.wait { ChatController<StartContext>.binding(pages.controller).map { $0.chatInteraction.peerId == shown && $0.isLoaded() } == true }, label)
            let state = try XCTUnwrap(ChatController<StartContext>.binding(pages.controller)).chatInteraction.presentation.interfaceState, waits = targets.isEmpty || shown != Self.alice || targets == [Self.alice]
            XCTAssertEqual(state.forwardMessageIds, waits ? [message.id] : [], label)
            XCTAssertEqual(state.forwardOptions, waits ? before.forwardOptions : .init(), label)
            XCTAssertEqual(chat.presentation.interfaceState.forwardMessageIds.isEmpty, !targets.isEmpty && targets != [Self.alice], label)
            XCTAssertEqual(chat.presentation.interfaceState.inputState.inputText, "note", label)
            for target in waits ? [] : targets {
                XCTAssertEqual(try XCTUnwrap(try messages(in: target).max { $0.id < $1.id }, label).forwardInfo == nil, hides, label)
            }
        }
        let openTopic = ShareUIHooks.openForumTopic
        defer { ShareUIHooks.openForumTopic = openTopic }
        for opens in [false, true] {
            var options = ChatForwardOptions(), carried: ChatForwardOptions?, steps: [Bool] = []
            options.hideNames = true
            ShareUIHooks.openForumTopic = { _, _, _, action, _, _ in
                if case let .forward(_, given, _, _)? = action { carried = given }
                return .single(opens)
            }
            finish(ForwardMessagesObject(context, messages: [message], options: options, chosen: { steps.append($0) }).perform(to: [Self.bob], threadId: 7) |> `catch` { _ in .complete() })
            XCTAssertEqual(carried, options)
            XCTAssertEqual(steps, opens ? [true] : [true, false])
        }
        let writableChannel = Self.peerId(Namespaces.Peer.CloudChannel, 7_770_201), supergroup = Self.peerId(Namespaces.Peer.CloudChannel, 7_770_202)
        var polls: [EngineRawMessage] = []
        try edit { tx in
            let makeChannel: (EnginePeer.Id, TelegramChannelInfo) -> TelegramChannel = { TelegramChannel(id: $0, accessHash: .personal($0.toInt64()), title: "Lab", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: $1, flags: [.isCreator], restrictionInfo: nil, adminRights: TelegramChatAdminRights(rights: [.canPostMessages]), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil) }
            tx.updatePeersInternal([makeChannel(writableChannel, .broadcast(.init(flags: []))), makeChannel(supergroup, .group(.init(flags: [])))]) { $1 }
            tx.updatePeerCachedData(peerIds: [Self.bob]) { _, _ in CachedUserData().withUpdatedSendPaidMessageStars(StarsAmount(value: 100, nanos: 0)) }
            let stored: [(Int32, TelegramMediaPollPublicity)] = [(921, .public), (922, .anonymous)]
            _ = tx.addMessages(stored.map { self.message($0.0, in: Self.group, "", at: 1_700_000_000 + $0.0, media: [TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: Int64($0.0)), publicity: $0.1, kind: .poll(multipleAnswers: false), text: "Vote", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)]) }, location: .UpperHistoryBlock)
            polls = stored.compactMap { tx.getMessage(EngineMessage.Id(peerId: Self.group, namespace: Namespaces.Message.Cloud, id: $0.0)) }
        }
        defer { try? edit { $0.updatePeerCachedData(peerIds: [Self.bob]) { _, _ in CachedUserData() } } }
        let publicPoll = try XCTUnwrap(polls.first), anonymousPoll = try XCTUnwrap(polls.dropFirst().first), backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
        for (poll, targets, mode, schedule, expected) in [(publicPoll, [writableChannel, me], "send", 0, "error"), (publicPoll, [writableChannel, Self.bob], "send", 0, "error"), (publicPoll, [writableChannel], "silent", 0, "error"), (publicPoll, [writableChannel], "schedule", 1_900_000_000, "error"), (publicPoll, [supergroup, me], "send", 0, "done"), (anonymousPoll, [writableChannel], "schedule", 1_900_000_000, "done")] as [(EngineRawMessage, [EnginePeer.Id], String, Int, String)] {
            let before = try targets.map { try [messages(in: $0).count, messages(in: $0, Namespaces.Message.ScheduledLocal).count] }
            var status: String?, steps: [Bool] = []
            let host = ShareHost(share: ForwardMessagesObject(context, messages: [poll], chosen: { steps.append($0) }), presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
            XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.shareSubmit, [.string("done"), .list(targets.map { .string(text($0)) }), .record([:]), .string(""), .list([]), .string(mode), .int(schedule), .string("sendButton")])), LoomCall { _, values in status = self.field("status", values.first)?.text }, backend))
            withExtendedLifetime(host) { XCTAssertTrue(Self.wait { status != nil }) }
            XCTAssertEqual(status, expected)
            XCTAssertEqual(steps, expected == "done" ? [true] : [])
            XCTAssertEqual(try targets.map { try [messages(in: $0).count, messages(in: $0, Namespaces.Message.ScheduledLocal).count] }, before.map { [$0[0] + (expected == "done" && schedule == 0 ? 1 : 0), $0[1] + (expected == "done" && schedule > 0 ? 1 : 0)] })
        }
    }

    func testTheKeysOfAPageRestWhileAWindowIsOpenOverIt() throws {
        let context = try context, window = Self.start.window, pages = context.bindings.rootNavigation(), commands = ["search_in_chat", "toggle_mute_chat", "edit_media", "show_settings"]
        let page = try page("chat.screen", state: ["peerId": .string(text(Self.alice)), "additional": .bool(true)]), chat = try XCTUnwrap(ChatController<StartContext>.binding(page))
        chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true)) }
        LoomScreens.open(page, in: pages, animated: false)
        XCTAssertTrue(Self.wait { chat.searchAvailable && window.focusTarget != nil && window.focusTarget === chat.genericView.header.searchResponder })
        chat.chatInteraction.update { $0.updatedSearchMode(.init(inSearch: false)) }
        func pressNumbers() {
            for key in [KeyboardKey.One, .Two] {
                window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, keyPress: key.rawValue, modifiers: [.meta, .alt], location: .zero))
            }
        }
        LoomScreens.present("boost.giveaway", context: context, native: ["peerId": Self.channel, "isGroup": false])
        _ = try opened("boost.giveaway")
        XCTAssertEqual(commands.map { window.perform(shortcut: $0) }, commands.map { _ in .rejected })
        pressNumbers()
        LoomModals.closeAll(in: window)
        XCTAssertEqual(window.perform(shortcut: "search_in_chat"), .invoked)
        XCTAssertIdentical(window.focusTarget, try XCTUnwrap(chat.genericView.header.searchResponder))
        XCTAssertTrue(pages.controller === page)
        pressNumbers()
        XCTAssertTrue(Self.wait { pages.controller !== page })
    }

    func testTheFormForAGiveawayOpensWithItsChannel() throws {
        LoomScreens.present("boost.giveaway", context: try context, native: ["peerId": Self.channel, "isGroup": false])
        let form = try opened("boost.giveaway")
        XCTAssertTrue(Self.wait { field("title", field("peer", value("setup", in: form))) == "Lab Channel" })
    }
}
