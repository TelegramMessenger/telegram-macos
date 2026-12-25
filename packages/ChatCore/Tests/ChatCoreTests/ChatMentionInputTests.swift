import ChatCore
import ChatInputText
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ChatMentionInputTests: XCTestCase {
    private func user(_ id: Int64, name: String, username: String?) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func channel(isBroadcast: Bool = false, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: isBroadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: isBroadcast ? TelegramChatAdminRights(rights: .canPostMessages) : nil, bannedRights: nil,
                        defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func message(_ media: [Media] = []) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [],
                localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func state(_ text: String, caret: Int? = nil) -> ChatTextInputState {
        let caret = caret ?? text.utf16.count
        return ChatTextInputState(inputText: text, selectionRange: caret ..< caret, attributes: [])
    }

    func testUsernameReplacesTheTypedPart() {
        let result = state("Hi @al").replacingMention(with: user(7, name: "Alice", username: "alice"))
        XCTAssertEqual(result?.inputText, "Hi @alice ")
        XCTAssertEqual(result?.selectionRange, 10 ..< 10)
        XCTAssertEqual(result?.attributes, [])
    }

    func testNameWithoutUsernameLinksToThePerson() {
        let result = state("Hi @al").replacingMention(with: user(7, name: "Zoë 😀", username: nil))
        XCTAssertEqual(result?.inputText, "Hi Zoë 😀 ")
        XCTAssertEqual(result?.attributes, [.uid(3 ..< 9, 7)])
    }

    func testTextAfterTheCaretStays() {
        XCTAssertEqual(state("@al and more", caret: 3).replacingMention(with: user(7, name: "Alice", username: "alice"))?.inputText, "@alice  and more")
    }

    func testTextWithoutMentionIsLeftAlone() {
        XCTAssertNil(state("Hi al").replacingMention(with: user(7, name: "Alice", username: "alice")))
    }

    func testNewSearchEndsTheOldOne() {
        let subscription = ChatContextQuerySubscription(), old = Promise<ChatContextQueryUpdate>(), ended = expectation(description: "The old search ends")
        subscription.subscribe((.mention(query: "a", includeRecent: false), old.get() |> afterDisposed { ended.fulfill() })) { _ in XCTFail("The old search has no result") }
        XCTAssertEqual(subscription.current, .mention(query: "a", includeRecent: false))
        subscription.subscribe(nil) { _ in }
        XCTAssertEqual(subscription.current, .mention(query: "a", includeRecent: false))

        let arrived = expectation(description: "The new search has a result")
        subscription.subscribe((.mention(query: "al", includeRecent: false), .single({ _ in .mentions([]) }))) { update in
            XCTAssertEqual(update(nil), .mentions([]))
            arrived.fulfill()
        }
        wait(for: [ended, arrived], timeout: 5)
        XCTAssertEqual(subscription.current, .mention(query: "al", includeRecent: false))
        subscription.cancel()
        XCTAssertNil(subscription.current)
    }

    func testForwardFollowsTheRightsOfTheChat() {
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let list = TelegramMediaTodo(flags: [], text: "List", textEntities: [], items: [])
        XCTAssertTrue(message([photo]).possibilityForwardTo(channel()))
        XCTAssertFalse(message([photo]).possibilityForwardTo(channel(banned: .banSendMedia)))
        XCTAssertTrue(message().possibilityForwardTo(channel(banned: .banSendMedia)))
        XCTAssertFalse(message([list]).possibilityForwardTo(channel(isBroadcast: true)))
        XCTAssertTrue(message([photo]).possibilityForwardTo(channel(isBroadcast: true)))
    }
}
