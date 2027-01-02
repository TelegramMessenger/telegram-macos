@_spi(Testing) import AccountTestSupport
import PlatformServices
import InputDataUI
import LocalAnimations
import LoomCompiler
import LoomApp
import LoomTelegram
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import XCTest
@testable import FeatureScreensUI

private final class SidebarTestEnvironment: SidebarUIEnvironment {
    var opened: [Int32] = []
    var picker: (shown: Set<EnginePeer.Id>, done: ([EnginePeer.Id]) -> Signal<Never, NoError>)?
    var communityCategories: Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> { .never() }
    func navigateToFilter(_ id: Int32) { opened.append(id) }
    func showComposeMenu() {}; func openPeerInfo(_ id: EnginePeer.Id) {}; func shareFolder(_ filter: ChatListFilter) {}; func deleteSharedFolder(_ filter: ChatListFilter) {}; func showFolderTagsPremium() {}
    func makeFolderDropTarget(screen: LoomScreenController, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> (any SidebarFolderDropTarget)? { nil }
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {}
    func peerCanBeSharedInFolder(_ peer: EnginePeer) -> Bool { false }
    func selectPeers(defaultSelectedIds: Set<EnginePeer.Id>, categories: [TelegramFilterCategory], limit: Int, limitReachedText: String, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>) { picker = (defaultSelectedIds, callback) }
}

final class SidebarUITests: XCTestCase {
    private func peer(_ v: Int64) -> EnginePeer.Id { testPeerId(Namespaces.Peer.CloudUser, v) }

    private func filter(_ id: Int32 = 10, categories: ChatListFilterPeerCategories = [], include: [EnginePeer.Id] = [], exclude: [EnginePeer.Id] = [], shared: Bool = false, muted: Bool = false, read: Bool = false, archived: Bool = false) -> ChatListFilter {
        var included = ChatListFilterIncludePeers(); included.setPeers(include)
        return .filter(id: id, title: .init(text: "Folder", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: shared, hasSharedLinks: false, categories: categories, excludeMuted: muted, excludeRead: read, excludeArchived: archived, includePeers: included, excludePeers: exclude, color: nil))
    }

    func testClassificationModelAndMenuSelection() {
        XCTAssertTrue(chatListFilterType(filter(categories: .all, muted: true, read: true)) == .unread && chatListFilterType(filter(categories: .all, muted: true)) == .unmuted && chatListFilterType(filter(categories: .bots)) == .bots && chatListFilterType(filter(categories: .bots, include: [peer(1)])) == .generic)
        XCTAssertEqual(FolderIcon(filter(categories: .channels)).emoticon.iconName, "Icon_Sidebar_Channel")

        let entity = MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 77))
        let orig = ChatListFilter.filter(id: 42, title: .init(text: "🔥 Work", entities: [entity], enableAnimations: false), emoticon: "🔥", data: filter(42, categories: .groups).data!)
        XCTAssertTrue(ChatListFilter.allChats.isAllChats && ChatListFilter.allChats.data == nil && ChatListFilter.allChats.entities.isEmpty && !ChatListFilter.allChats.enableAnimations && ChatListFilter.allChats.folderId == -1)
        XCTAssertTrue(FolderEditor.edit(.allChats, ["title": "X", "entities": [["type": "customEmoji", "offset": 0, "length": 2, "fileId": "77"]], "animated": true]) == .allChats && FolderEditor.edit(.allChats, ["title": "X", "entities": [], "animated": true]) == .allChats && ChatListFilter.allChats.withUpdatedData(orig.data!) == .allChats)
        let renamed = FolderEditor.edit(orig, ["title": "Team", "entities": [], "animated": true]), newData = filter(42, categories: .bots).data!
        XCTAssertTrue(!orig.isAllChats && orig.folderId == 42 && orig.title == "🔥 Work" && orig.entities == [entity] && !orig.enableAnimations && renamed.title == "Team" && renamed.entities.isEmpty && renamed.enableAnimations && renamed.folderId == 42 && renamed.emoticon == orig.emoticon && renamed.data == orig.data && orig.withUpdatedData(newData).data == newData)

        let ids = (1...105).map { peer(Int64($0)) }, added = sidebarMenuAddingPeers(filter(exclude: [peer(1), peer(105)]).data!, peerIds: [ids[0]] + ids, limit: 100)
        XCTAssertTrue(added.includePeers.peers == Array(ids.prefix(100)) && added.excludePeers == [peer(105)])

        let hid = filter(include: [peer(1), peer(99)], exclude: [peer(2), peer(88)])
        XCTAssertEqual(sidebarMenuAddingPeers(hid.data!, peerIds: [peer(5)], limit: 100, keepsUnlisted: { $0 == peer(99) }).includePeers.peers, [peer(5), peer(99)])
    }

    func testMenuAddingPeersUsesTheAccountLimitAndKeepsExistingChats() {
        let ids = (1...151).map { peer(Int64($0)) }, data = filter(include: Array(ids.prefix(150))).data!
        XCTAssertEqual(sidebarMenuAddingPeers(data, peerIds: ids, limit: 200).includePeers.peers, ids)
        XCTAssertEqual(sidebarMenuAddingPeers(data, peerIds: ids, limit: 100).includePeers.peers, Array(ids.prefix(150)))
    }

    func testMenuAddingPeersKeepsUnlistedChatsAtTheLimit() {
        let ids = (1...105).map { peer(Int64($0)) }, hidden = Array(ids[95..<100]), picked = Array(ids.prefix(95) + ids.suffix(5))
        let added = sidebarMenuAddingPeers(filter(include: Array(ids.prefix(100))).data!, peerIds: picked, limit: 100, keepsUnlisted: { hidden.contains($0) })
        XCTAssertEqual(added.includePeers.peers, Array(ids.prefix(95)) + hidden)
    }

    func testEmojiSessionAndMenuActions() {
        let emojiType = MessageTextEntityType.CustomEmoji(stickerPack: nil, fileId: 7)
        XCTAssertTrue(SidebarEmoji(MessageTextEntity(range: 0 ..< 5, type: .Bold)) == nil && SidebarEmoji(MessageTextEntity(range: -5 ..< 0, type: emojiType)) == nil)
        let emoji = SidebarEmoji(MessageTextEntity(range: -5 ..< 2, type: emojiType))
        XCTAssertTrue(emoji?.offset == 0 && emoji?.length == 2 && emoji?.fileId == "7")

        let session = LeftSidebarSession(); session.state = SidebarState(tabs: [.allChats, filter(15)], selectedFilterId: 15)
        XCTAssertTrue(session.entry(-1) == .allChats && session.entry(15)?.folderId == 15 && session.entry(999) == nil)
        XCTAssertEqual(["edit", "editFolders", "addChats", "markRead", "mute", "unmute", "share", "delete"].map(SidebarMenuAction.init(rawValue:)), [.edit, .editFolders, .addChats, .markRead, .mute, .unmute, .share, .delete])
        XCTAssertNil(SidebarMenuAction(rawValue: "rename"))
    }

    func testFolderSelectionFrameAndDropArtwork() throws {
        drawSidebarPictures()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let screen = try LoomScreenController(.bundled(id: "sidebar.folders", bundle: .module), environment: LoomUIEnvironment { context })
        screen._frameRect = CGRect(x: 0, y: 0, width: 80, height: 700); screen.loadViewIfNeeded()
        let view = try XCTUnwrap(screen.platformView), window = FeatureTestWindow(CGSize(width: 80, height: 700))
        view.structuralAnimation = 0
        window.contentView?.addSubview(screen.view)
        defer { window.close() }
        let session = LeftSidebarSession(), work = filter(2), shared = filter(3, shared: true)
        func check(_ tabs: [ChatListFilter], _ selected: String, _ expected: ChatListFilter?) throws {
            session.state = SidebarState(tabs: tabs, selectedFilterId: -1)
            let rows: [Value] = tabs.map { tab in
                .record(["id": .string(String(tab.folderId)), "title": .string("Folder"), "spans": [["text": "Folder"]], "icon": .string(""), "all": .bool(tab.isAllChats),
                         "shared": .bool(tab.data?.isShared == true), "iw": .int(36), "ih": .int(30), "unread": .int(0)])
            }
            XCTAssertTrue(screen.handle("update", [["rows": .list(rows), "selectedId": .string(selected), "scale": .int(2), "premium": .bool(true)]]))
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let frame = session.selectedFolderFrame(in: screen)
            XCTAssertEqual(frame?.0, expected)
            if let expected {
                let row = try XCTUnwrap(view.pageRect(id: "folder.\(expected.folderId)"))
                XCTAssertEqual(frame?.1, view.convert(row, to: nil))
            }
            let targets = session.folderDropTargets(in: view)
            XCTAssertEqual(targets.map { $0.1 }, tabs.map { "folder.\($0.folderId)" })
            for (tab, id, parts) in targets {
                let icon = try XCTUnwrap(view.snapshot(id: parts[0], scale: 2))
                let title = try XCTUnwrap(view.snapshot(id: parts[2], scale: 2))
                let art = try XCTUnwrap(SidebarFolderDropArtwork(id: id, screen: screen) { [icon, nil, title] })
                XCTAssertEqual(art.selected, tab == expected)
                XCTAssertNotNil(art.images[0].0)
                XCTAssertNotNil(art.images[0].2)
                XCTAssertEqual(art.images[0].1 === icon, art.selected)
                XCTAssertEqual(art.images[2].1 === title, art.selected)
                XCTAssertEqual(art.images[2].0 === title, !art.selected)
                XCTAssertTrue(art.images[2].0 === art.images[2].2)
            }
        }
        try check([.allChats, work, shared], "-1", .allChats)
        try check([.allChats, work, shared], "2", work)
        try check([.allChats, shared, work], "2", work)
        try check([.allChats, shared], "2", nil)
        let snapshot = try XCTUnwrap(view.snapshot(id: "folder.icon.-1", scale: 2))
        XCTAssertNil(SidebarFolderDropArtwork(id: "folder.2", screen: screen) { [snapshot, nil, snapshot] })
        try check([.allChats, shared], "3", shared)
    }

    func testFolderTapOpensItOnceAndSaysWhetherItIsAlreadyOpen() throws {
        FeatureScreensTestTheme.install()
        let navigation = SidebarTestEnvironment(), work = filter(2), shared = filter(3, shared: true)
        var reported: [Bool] = []
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        context.libraries.implementAction("foldersSidebar.select") { args, call in
            guard args.count == 2, case let .bool(selected) = args[1], let id = Int32(args[0].text), let session: LeftSidebarSession = call.ownerScreen?.hostObject("foldersSidebar"), session.entry(id) != nil else { return XCTFail("\(args)") }
            reported.append(selected)
            session.select(id, alreadyOpen: selected)
        }
        let screen = try LoomScreenController(.bundled(id: "sidebar.folders", bundle: .module), environment: LoomUIEnvironment { context }, hostTextRegistry: LoomHostText())
        let session = screen.hostObject("foldersSidebar") { LeftSidebarSession(environment: navigation) }
        screen._frameRect = CGRect(x: 0, y: 0, width: 80, height: 700); screen.loadViewIfNeeded()
        let view = try XCTUnwrap(screen.platformView)
        func show(_ tabs: [ChatListFilter], selected: Int32) {
            session.state = SidebarState(tabs: tabs, selectedFilterId: selected)
            let rows: [Value] = tabs.map { ["id": .string(String($0.folderId)), "title": "Folder", "icon": "", "all": .bool($0.isAllChats), "iw": 36, "ih": 30, "unread": 0] }
            XCTAssertTrue(view.handleTaking("update", [["rows": .list(rows), "selectedId": .string(String(selected)), "scale": 2, "premium": true]]))
        }
        func tap(_ id: Int32, alreadyOpen: Bool, line: UInt = #line) throws {
            (reported, navigation.opened) = ([], [])
            let row = try XCTUnwrap(view.element(withId: "folder.\(id)"), line: line)
            view.runtime.perform(action: try XCTUnwrap(row.style.onTap, line: line), on: row)
            XCTAssertEqual(reported, [alreadyOpen], line: line); XCTAssertEqual(navigation.opened, [id], line: line)
        }
        show([.allChats, work, shared], selected: -1)
        try tap(-1, alreadyOpen: true); try tap(2, alreadyOpen: false); try tap(3, alreadyOpen: false)
        show([.allChats, work, shared], selected: 2)
        try tap(2, alreadyOpen: true); try tap(-1, alreadyOpen: false)
        #if os(macOS)
        view.focus(view.element(withId: "folder.2"))
        #endif
        show([.allChats, shared, work], selected: 2)
        #if os(macOS)
        XCTAssertEqual(view.focused?.style.id, "folder.2")
        #endif
        XCTAssertEqual(session.folderDropTargets(in: view).map { $0.1 }, ["folder.-1", "folder.3", "folder.2"])
        XCTAssertEqual(session.selectedFolderFrame(in: screen)?.0, work)
        try tap(2, alreadyOpen: true)
        show([.allChats, shared], selected: 2)
        XCTAssertNil(session.selectedFolderFrame(in: screen))
        try tap(-1, alreadyOpen: false); try tap(3, alreadyOpen: false)
        show([.allChats, shared], selected: 3)
        try tap(3, alreadyOpen: true)
    }
}

final class SidebarFolderAddChatsTests: OfflinePageTestCase {
    func testAddChatsKeepsWhatHappenedToTheFolderWhileTheListWasOpen() throws {
        try open()
        let chats = (1 ... 4).map { testPeerId(Namespaces.Peer.CloudUser, Int64($0)) }, (kept, removed, added, picked) = (chats[0], chats[1], chats[2], chats[3])
        let environment = SidebarTestEnvironment(), shown = folder(2, "Work", include: [kept, removed])
        _ = try OfflineAccount.first(context.engine.peers.updateChatListFiltersInteractively { _ in [shown] }, timeout: 15)

        performFilterMenuAction(.addChats, filter: shown, context: context, environment: environment)
        let picker = try XCTUnwrap(environment.picker)
        XCTAssertEqual(picker.shown, [kept, removed])

        _ = try OfflineAccount.first(context.engine.peers.updateChatListFiltersInteractively { _ in [folder(2, "Work", include: [added, kept])] }, timeout: 15)
        try OfflineAccount.first(picker.done([kept, removed, picked]) |> map { _ -> Void in } |> then(.single(())), timeout: 15)

        let result = try OfflineAccount.first(context.engine.peers.updateChatListFiltersInteractively { $0 }, timeout: 15)
        XCTAssertEqual(result.first?.data?.includePeers.peers, [picked, added, kept])
    }
}
