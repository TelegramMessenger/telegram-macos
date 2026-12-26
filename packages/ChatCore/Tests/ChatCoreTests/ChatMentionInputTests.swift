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
}
