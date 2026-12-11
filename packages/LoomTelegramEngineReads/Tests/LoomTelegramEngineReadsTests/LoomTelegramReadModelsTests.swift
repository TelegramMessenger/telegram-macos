import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import LoomTelegramEngineReads

final class LoomTelegramReadModelsTests: XCTestCase {
    func testHistoryProjectionUsesHostInitialsAndPreservesReadState() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let author = TelegramUser(id: peerId, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [],
                                  botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                                  nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                  subscriberCount: nil, verificationIconFileId: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100, flags: [.Incoming],
                              tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "Hello",
                              attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let original = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(original) }
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: original.peerDisplayTitle, peerDisplayLetters: { peer in
            XCTAssertEqual(peer.id, peerId)
            return ["D"]
        }))

        let entry = MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        guard case let .record(history) = project(entry),
              case let .record(event) = project(message),
              case let .record(authorRecord)? = history["author"] else {
            return XCTFail("Expected Telegram message and author records")
        }
        XCTAssertEqual(history["id"], .string("message:0:42:0:7"))
        XCTAssertEqual(history["text"], .string("Hello"))
        XCTAssertEqual(authorRecord["initials"], .string("D"))
        XCTAssertEqual(history["isRead"], .bool(true))
        XCTAssertEqual(event["isRead"], .bool(false))
        XCTAssertEqual(history["author"], event["author"])
    }

    func testGeneratedProjectionKeepsOptionalFieldsAndStringIdentifiers() {
        let call = EngineGroupCallDescription(id: 9_007_199_254_740_993, accessHash: 0, title: nil, scheduleTimestamp: 42, subscribedToScheduled: true, isStream: nil)
        XCTAssertEqual(project(call), .record([
            "id": .string("9007199254740993"),
            "title": .null,
            "scheduledAt": .int(42),
            "subscribed": .bool(true),
            "isStream": .null,
        ]))
    }
}
