import InAppSettings
import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatListUI

final class ChatListFilterContainsTests: XCTestCase {
    func testAFolderHoldsTheChatsPinnedInIt() {
        func user(_ value: Int64) -> TelegramUser {
            TelegramUser(id: .init(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value)), accessHash: nil, firstName: "Peer", lastName: nil, username: nil, phone: nil,
                         photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                         profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
        let pinned = user(1), added = user(2), other = user(3)
        var includePeers = ChatListFilterIncludePeers()
        _ = includePeers.addPeer(added.id)
        _ = includePeers.addPinnedPeer(pinned.id)
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true,
                                      includePeers: includePeers, excludePeers: [], color: nil)
        let folder = ChatListFilter.filter(id: 5, title: .init(text: "Folder", entities: [], enableAnimations: false), emoticon: nil, data: data)
        let state = SearchPeerFolderState(groupId: .root, isMuted: false, isUnread: false, isContact: false, hasUnreadMention: nil, communityCategories: [:])
        XCTAssertEqual([pinned, added, other].map {
            state.contains($0, in: folder)
        }, [true, true, false])
    }
}
