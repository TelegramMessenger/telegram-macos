import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListFolderSelectionTests: XCTestCase {
    private func folder(_ id: Int32, isShared: Bool = false, excludeArchived: Bool = false) -> ChatListFilter {
        .filter(id: id, title: ChatFolderTitle(text: "Folder \(id)", entities: [], enableAnimations: false), emoticon: nil,
                data: ChatListFilterData(isShared: isShared, hasSharedLinks: isShared, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: excludeArchived, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }
    private func data(selecting index: Int) -> FilterData {
        let tabs: [ChatListFilter] = [.allChats, folder(1), folder(2), folder(3)]
        return FilterData(filter: tabs[index], tabs: tabs, requestTimestamp: 0)
    }

    func testFolderLockingPagingQueryAndSharedPoll() {
        for (idx, another, premium, locked) in [(3, true, false, true), (2, true, false, false), (3, true, true, false), (3, false, false, false)] {
            XCTAssertEqual(chatListFolderSelectionIsLocked(data(selecting: idx), selectsAnotherFolder: another, isPremium: premium, freeLimit: 2), locked)
        }
        XCTAssertTrue(FilterData().isFirst)
        let current = data(selecting: 1)
        XCTAssertFalse(current.isFirst)
        XCTAssertNotEqual(current.query, data(selecting: 2).query)
        XCTAssertNotEqual(current.query, current.withUpdatedFilter(folder(1, excludeArchived: true)).query)
        XCTAssertNotEqual(current.query, current.withUpdatedRequest(.Initial(100, nil), removeAnimation: false).query)
        XCTAssertEqual(current.query, current.withUpdatedSidebar(true).withUpdatedShowTags(true).query)
        XCTAssertNil(chatListFolderUpdatesPollId(for: .allChats))
        XCTAssertNil(chatListFolderUpdatesPollId(for: ChatListAgentsFolder.filter))
        XCTAssertNil(chatListFolderUpdatesPollId(for: folder(7)))
        XCTAssertEqual(chatListFolderUpdatesPollId(for: folder(9, isShared: true)), 9)

        let tabs = [folder(2), .allChats]
        let original = FilterData(filter: tabs[0], tabs: tabs, sidebar: true, showTags: true, request: .Initial(77, nil), badges: .init(total: 8, filters: []), requestTimestamp: 10, isTop: false)
        let changed = original.withUpdatedIsTop(true).withUpdatedSidebar(false).withUpdatedShowTags(false).withUpdatedBadges(.init(total: 3, filters: [])).withUpdatedTabs([.allChats]).withUpdatedFilter(nil)
        XCTAssertEqual(changed, FilterData(tabs: [.allChats], request: .Initial(77, nil), badges: .init(total: 3, filters: []), requestTimestamp: 10))
        XCTAssertTrue(changed.isEmpty && changed.isFirst)
        XCTAssertEqual(original.withUpdatedFilter(nil), original)
        XCTAssertEqual(original.withUpdatedRequest(original.request, removeAnimation: false), original)
        XCTAssertNotEqual(original.withUpdatedRequest(original.request, removeAnimation: true).requestTimestamp, original.requestTimestamp)
    }

    func testPinLimitNamesThePlaceOfTheChat() {
        XCTAssertEqual(chatListPinLimit(filter: .allChats, group: .root), .pin)
        XCTAssertEqual(chatListPinLimit(filter: .allChats, group: .archive), .pinInArchive)
        XCTAssertEqual(chatListPinLimit(filter: folder(7), group: .root), .pinInFolders(.group(7)))
        XCTAssertEqual(chatListPinLimit(filter: folder(8), group: .archive), .pinInFolders(.group(8)))
    }
}
