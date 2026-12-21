import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import TelegramCore
@testable import ChatListUI

final class PeersListStateTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        applyMacEnglishStrings()
    }

    func testPeersListNavigationBarLeftPositionAndInputActivities() {
        let forumPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))
        XCTAssertEqual(peersListNavigationBarLeftPosition(sidebar: false, isFilterEmpty: true, mode: .plain, splitState: .dual), Window.controlsInset)
        XCTAssertEqual(peersListNavigationBarLeftPosition(sidebar: false, isFilterEmpty: true, mode: .plain, splitState: .minimisize), 0)
        XCTAssertEqual(peersListNavigationBarLeftPosition(sidebar: false, isFilterEmpty: true, mode: .forum(forumPeerId, true, false), splitState: .dual), 0)
        XCTAssertEqual(peersListNavigationBarLeftPosition(sidebar: true, isFilterEmpty: true, mode: .plain, splitState: .dual), Window.controlsInset)
        XCTAssertEqual(peersListNavigationBarLeftPosition(sidebar: true, isFilterEmpty: false, mode: .plain, splitState: .dual), 0)

        let uid = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let user = TelegramUser(id: uid, accessHash: nil, firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let space = PeerActivitySpace(peerId: uid, category: .global)
        let typing: [PeerActivitySpace: [PeerListState.InputActivities.Activity]] = [space: [.init(user, .typingText)]]
        XCTAssertNil(mergePeerListInputActivities(current: nil, next: [:]))
        let first = mergePeerListInputActivities(current: nil, next: typing)
        XCTAssertEqual(first, .init(activities: typing))
        XCTAssertEqual(mergePeerListInputActivities(current: first, next: typing), first)
        XCTAssertEqual(mergePeerListInputActivities(current: first, next: [:]), .init(activities: [:]))
    }
}

extension PeersListStateTests {
    func testMediaSearchKeepsPeerAndDirectorySearchClearsIt() {
        typealias Tag = PeerListState.SelectedSearchTag
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(27))
        let media: [(Tag, MessageTags)] = [(.photos, .photo), (.videos, .video), (.music, .music), (.links, .webPage), (.voice, .voiceOrInstantVideo), (.files, .file), (.gif, .gif)]
        for (tag, mask) in media {
            XCTAssertEqual(tag.messageTags, mask)
            XCTAssertEqual(tag.searchTags(id, hashtag: nil).peerTag, id)
            XCTAssertEqual(tag.searchOptions, [.messages])
        }
        for tag in [Tag.downloads, .channels, .apps, .globalPosts] {
            XCTAssertNil(tag.messageTags)
            XCTAssertNil(tag.searchTags(id, hashtag: nil).peerTag)
        }
        XCTAssertEqual(Tag.chats.searchTags(id, hashtag: nil).peerTag, id)
        XCTAssertEqual(Tag.chats.searchOptions, [.chats, .messages])
        XCTAssertEqual(Tag.downloads.searchOptions, [])
    }

    func testModeHeaderFamilies() {
        let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))
        let cases: [(PeerListMode, Bool, Bool, Bool)] = [
            (.plain, true, false, false), (.folder(.archive), true, false, false),
            (.folder(.root), false, false, false), (.filter(5), false, false, false),
            (.forum(id, false, true), true, true, false), (.forum(id, true, false), true, true, true),
            (.savedMessagesChats(peerId: id), true, true, false), (.community(id), false, false, false)
        ]
        for (mode, plain, forumLike, full) in cases {
            XCTAssertEqual(mode.isPlain, plain)
            XCTAssertEqual(mode.isForumLike, forumLike)
            XCTAssertEqual(mode.isFullForum, full)
        }
    }
}

extension PeersListStateTests {
    func testLocalizedShellTitles() {
        let shell = ChatListShell()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(91))
        var state = PeerListState.initialize(false)
        func title(_ mode: PeerListMode, forum: String? = nil) -> String {
            state.mode = mode
            shell.configure(state, swiping: false)
            return shell.title(forum: forum)
        }
        XCTAssertEqual(title(.plain), "Chats")
        XCTAssertEqual(title(.folder(.archive)), "Archived Chats")
        XCTAssertEqual(title(.forum(peerId, true, false)), "Forum")
        XCTAssertEqual(title(.forum(peerId, true, false), forum: "Design"), "Design")
        XCTAssertEqual(title(.community(peerId)), "Chats")
        state.isContacts = true
        XCTAssertEqual(title(.plain), "Contacts")
        XCTAssertEqual(title(.savedMessagesChats(peerId: peerId)), "Saved Messages")
    }
}
