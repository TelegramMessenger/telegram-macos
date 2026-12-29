import TelegramCore
import XCTest
@testable import HiddenChats

private func peerId(_ value: Int64) -> EnginePeer.Id {
    EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value))
}

private func user(_ value: Int64, username: String?) -> TelegramUser {
    TelegramUser(id: peerId(value), accessHash: nil, firstName: "Alice", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

final class HiddenChatsVisibilityTests: XCTestCase {
    func testAPrivateListDecidesAloneWhichChatsAreVisible() {
        let hidden = HiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: nil)
        XCTAssertFalse(hidden.isPrivate)
        XCTAssertEqual([1, 2].map { hidden.isVisible(peerId($0)) }, [false, true])
        let inPrivate = HiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: [peerId(1)])
        XCTAssertTrue(inPrivate.isPrivate)
        XCTAssertEqual([1, 2].map { inPrivate.isVisible(peerId($0)) }, [true, false])
        XCTAssertTrue(HiddenChatsVisibility.unfiltered.isVisible(peerId(1)))
    }

    func testAHiddenChatIsSilentUntilThePrivateListNamesIt() {
        let outside = HiddenChatsVisibility(hiddenPeerIds: [peerId(1), peerId(2)], privatePeerIds: nil)
        let inside = HiddenChatsVisibility(hiddenPeerIds: [peerId(1), peerId(2)], privatePeerIds: [peerId(1)])
        XCTAssertEqual([1, 2, 3].map { outside.allowsActivity(from: peerId($0)) }, [false, false, true])
        XCTAssertEqual([1, 2, 3].map { inside.allowsActivity(from: peerId($0)) }, [true, false, true])
        XCTAssertEqual([1, 2, 3].map { inside.opensWithoutHistory(peerId($0)) }, [false, true, false])
    }

    func testAHiddenUserLooksLikeAStrangerFromFourLettersOfTheUsername() {
        let hidden = HiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: nil)
        let alice = user(1, username: "AliceSmith")
        XCTAssertTrue(hidden.showsAsStranger(alice.id, addressName: alice.addressName, query: "  @Alic\n"))
        XCTAssertTrue(hidden.showsAsStranger(alice.id, addressName: alice.addressName, query: "alicesmith"))
        XCTAssertFalse(hidden.showsAsStranger(alice.id, addressName: alice.addressName, query: "@ali"))
        XCTAssertFalse(hidden.showsAsStranger(alice.id, addressName: alice.addressName, query: "smith"))
        XCTAssertFalse(hidden.showsAsStranger(peerId(1), addressName: user(1, username: nil).addressName, query: "alice"))
        XCTAssertFalse(hidden.showsAsStranger(peerId(2), addressName: user(2, username: "AliceSmith").addressName, query: "alice"))
        XCTAssertFalse(HiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: []).showsAsStranger(alice.id, addressName: alice.addressName, query: "alice"))
    }
}
