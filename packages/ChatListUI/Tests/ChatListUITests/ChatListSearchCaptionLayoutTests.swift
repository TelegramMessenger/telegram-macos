import Postbox
import ContextTestSupport
import TelegramCore
import LoomCore; import LoomUI; import FoundationUtils; import Colors
import XCTest
@testable import ChatListUI

final class ChatListSearchCaptionLayoutTests: XCTestCase {
    func testSearchRowMeasuresItsTitleWhileLayingOut() throws {
        UITestBootstrap.install()
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let user = TelegramUser(id: peerId, accessHash: nil, firstName: "Alice", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let topic = EngineChatList.ForumTopicData(id: 1, title: "Topic", iconFileId: nil, iconColor: 0, maxOutgoingReadMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), isUnread: false, threadPeer: nil)
        let item = ChatListRowItem(CGSize(width: 320, height: 60), context: SearchCaptionTestContext(peerId: accountId), stableId: .chatId(.chatList(peerId), peerId, 1), mode: .chat, messages: [], renderedPeer: EngineRenderedPeer(RenderedPeer(peer: user)), forumTopicItems: [topic], projectsSearchCaptions: true)
        let captions = try XCTUnwrap(item.searchCaptions)
        XCTAssertEqual(captions.title, "Alice"); XCTAssertGreaterThan(captions.titleHeight, 0)
        item.makeSize(480)
        XCTAssertEqual(item.searchCaptions?.titleHeight, captions.titleHeight)
    }
}

final class SearchCaptionTestContext: TestAccountContext, TestSharedContext {
    var allowsDefaults: Bool { false }
    var sharedContext: SearchCaptionTestContext { self }
    private let fixturePeerId: PeerId
    init(peerId: PeerId) { self.fixturePeerId = peerId }
    var peerId: PeerId { fixturePeerId }
    var layout: SplitViewState { .single }
    var timeDifference: TimeInterval { 0 }
    var contentSettings = ContentSettings.default
    var isFrozen: Bool { false }
    var contentConfig = ContentSettingsConfiguration.default
}
