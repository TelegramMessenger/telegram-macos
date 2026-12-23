import InAppSettings
import LocalAnimations
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class SidebarUITests: XCTestCase {
    private func peer(_ v: Int64) -> PeerId { testPeerId(Namespaces.Peer.CloudUser, v) }

    private func filter(_ id: Int32 = 10, categories: ChatListFilterPeerCategories = [], include: [PeerId] = [], exclude: [PeerId] = [], shared: Bool = false, hasLinks: Bool = false, muted: Bool = false, read: Bool = false, archived: Bool = false) -> ChatListFilter {
        var included = ChatListFilterIncludePeers(); included.setPeers(include)
        return .filter(id: id, title: .init(text: "Folder", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(isShared: shared, hasSharedLinks: hasLinks, categories: categories, excludeMuted: muted, excludeRead: read, excludeArchived: archived, includePeers: included, excludePeers: exclude, color: nil))
    }

    func testClassificationModelAndMenuSelection() {
        XCTAssertTrue(chatListFilterType(filter(categories: .all, muted: true, read: true)) == .unread && chatListFilterType(filter(categories: .all, muted: true)) == .unmuted && chatListFilterType(filter(categories: .bots)) == .bots && chatListFilterType(filter(categories: .bots, include: [peer(1)])) == .generic)
        XCTAssertEqual(FolderIcon(filter(categories: .channels)).emoticon.iconName, "Icon_Sidebar_Channel")

        let entity = MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 77))
        let orig = ChatListFilter.filter(id: 42, title: .init(text: "🔥 Work", entities: [entity], enableAnimations: false), emoticon: "🔥", data: filter(42, categories: .groups).data!)
        XCTAssertTrue(ChatListFilter.allChats.isAllChats && ChatListFilter.allChats.data == nil && ChatListFilter.allChats.customTitle == nil && !ChatListFilter.allChats.enableAnimations && ChatListFilter.allChats.sidebarId == -1)
        XCTAssertTrue(ChatListFilter.allChats.withUpdatedTitle(string: "X", entities: [entity], enableAnimations: true) == .allChats && ChatListFilter.allChats.withUpdatedTitle(.init(text: "X", entities: [], enableAnimations: true)) == .allChats && ChatListFilter.allChats.withUpdatedData(orig.data!) == .allChats)
        let renamed = orig.withUpdatedTitle(string: "Team", entities: [], enableAnimations: true), newData = filter(42, categories: .bots).data!
        XCTAssertTrue(!orig.isAllChats && orig.sidebarId == 42 && orig.title == "🔥 Work" && orig.entities == [entity] && !orig.enableAnimations && renamed.title == "Team" && renamed.entities.isEmpty && renamed.enableAnimations && renamed.sidebarId == 42 && orig.withUpdatedData(newData).data == newData)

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

    func testSharingLimitsEmojiSessionAndMenuActions() {
        let folders = [filter(shared: true)]
        for (cur, prem, fLim, iLim, expF, expI) in [
            (filter(), false, 1, 0, true, true), (filter(), true, 1, 0, true, false), (filter(shared: true, hasLinks: true), true, 1, 0, false, true),
            (filter(shared: true, hasLinks: false), false, 1, 0, true, true), (filter(), false, 2, 1, false, false),
        ] as [(ChatListFilter, Bool, Int, Int, Bool, Bool)] {
            let r = sidebarSharingLimits(filters: folders, current: cur, links: nil, isPremium: prem, filtersLimit: fLim, invitesLimit: iLim)
            XCTAssertTrue(r.limitFilters == expF && r.limitInvites == expI)
        }
        let emojiType = MessageTextEntityType.CustomEmoji(stickerPack: nil, fileId: 7)
        XCTAssertTrue(SidebarEmoji(MessageTextEntity(range: 0 ..< 5, type: .Bold)) == nil && SidebarEmoji(MessageTextEntity(range: -5 ..< 0, type: emojiType)) == nil)
        let emoji = SidebarEmoji(MessageTextEntity(range: -5 ..< 2, type: emojiType))
        XCTAssertTrue(emoji?.offset == 0 && emoji?.length == 2 && emoji?.fileId == "7")

        let session = LeftSidebarSession(); session.state = SidebarState(tabs: [.allChats, filter(15)], selectedFilterId: 15)
        let all = session.entry(.string("-1")), custom = session.entry(.string("15"))
        XCTAssertTrue(all?.filter == .allChats && all?.selected == false && custom?.filter.sidebarId == 15 && custom?.selected == true)
        for missing: Value? in [.string("999"), .string("abc"), .null, nil] { XCTAssertNil(session.entry(missing)) }
        XCTAssertEqual(["edit", "editFolders", "addChats", "markRead", "mute", "unmute", "share", "delete"].map(SidebarMenuAction.init(rawValue:)), [.edit, .editFolders, .addChats, .markRead, .mute, .unmute, .share, .delete])
        XCTAssertNil(SidebarMenuAction(rawValue: "rename"))
    }
}
