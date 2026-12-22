import Localization
import Postbox
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class TodoServiceTextTests: XCTestCase {
    private func apply(_ strings: [String: String]) {
        let localization = TelegramCore.Localization(version: 0, entries: strings.map { .string(key: $0.key, value: $0.value) })
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: localization, customPluralizationCode: nil), secondaryComponent: nil))
    }

    override func tearDown() {
        apply([:])
        super.tearDown()
    }

    func testAddedTaskEntitiesStayOnTheirTaskInUTF16() {
        apply(["Chat.Service.Todo.Added.Multi": "{author} added new tasks {values} to {task}."])
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peer = TelegramUser(id: peerId, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        func message(_ id: Int32, attributes: [MessageAttribute] = [], media: [Media] = [], associated: [Message] = []) -> Message {
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: attributes, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(Dictionary(uniqueKeysWithValues: associated.map { ($0.id, $0) })), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let todo = message(1, media: [TelegramMediaTodo(flags: [], text: "Shopping list", textEntities: [], items: [], completions: [])])
        let reply = ReplyMessageAttribute(messageId: todo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let context = ServiceTextContext(message: message(2, attributes: [reply], associated: [todo]), peer: peer, accountPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), authorId: peerId, authorName: "Ada", isReplied: false)

        let (text, entities) = context.todoText(.todoAppendTasks([
            .init(text: "\u{1F34E}", entities: [], id: 1),
            .init(text: "\u{1F3B2}", entities: [.init(range: 0..<2, type: .Bold)], id: 2)
        ]))

        XCTAssertEqual(text, "Ada added new tasks '\u{1F34E}', '\u{1F3B2}' to 'Shopping list'.")
        XCTAssertEqual(entities.map { (text as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) }, ["\u{1F3B2}"])
    }
}
