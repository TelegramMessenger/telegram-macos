import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListFolderSelectionTests: XCTestCase {
    private func folder(_ id: Int32, isShared: Bool = false) -> ChatListFilter {
        let data = ChatListFilterData(isShared: isShared, hasSharedLinks: isShared, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil)
        return .filter(id: id, title: ChatFolderTitle(text: "Folder \(id)", entities: [], enableAnimations: false), emoticon: nil, data: data)
    }

    private func data(selecting index: Int) -> FilterData {
        let tabs: [ChatListFilter] = [.allChats, folder(1), folder(2), folder(3)]
        return FilterData(filter: tabs[index], tabs: tabs, requestTimestamp: 0)
    }

    func testSelectingAFolderPastTheFreeLimitIsLocked() {
        XCTAssertTrue(chatListFolderSelectionIsLocked(data(selecting: 3), selectsAnotherFolder: true, isPremium: false, freeLimit: 2))
    }

    func testSelectingAFolderWithinTheFreeLimitIsAllowed() {
        XCTAssertFalse(chatListFolderSelectionIsLocked(data(selecting: 2), selectsAnotherFolder: true, isPremium: false, freeLimit: 2))
    }

    func testPremiumUsersAreNeverLocked() {
        XCTAssertFalse(chatListFolderSelectionIsLocked(data(selecting: 3), selectsAnotherFolder: true, isPremium: true, freeLimit: 2))
    }

    func testBadgeAndPagingUpdatesOfTheSelectedFolderAreNotLocked() {
        XCTAssertFalse(chatListFolderSelectionIsLocked(data(selecting: 3), selectsAnotherFolder: false, isPremium: false, freeLimit: 2))
    }

    func testFolderUpdatesPollOnlySharedFolders() {
        XCTAssertNil(chatListFolderUpdatesPollId(for: .allChats))
        XCTAssertNil(chatListFolderUpdatesPollId(for: ChatListAgentsFolder.filter))
        XCTAssertNil(chatListFolderUpdatesPollId(for: folder(7)))
        XCTAssertEqual(chatListFolderUpdatesPollId(for: folder(9, isShared: true)), 9)
    }
}
