import AppKit
import XCTest
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
@testable import ChatUI

private final class AssistantContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind
    let messageLimit: Int? = nil
    var streaming = false
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }

    init(_ kind: ChatCustomContentsKind) {
        self.kind = kind
    }

    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> { .never() }
    func isStreaming(_ message: Message) -> Bool { streaming }
    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> { .single([]) }
    func loadMore() {}
}

final class ChatAssistantRowsTests: XCTestCase {
    private let me = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100)), accessHash: nil, firstName: "Me", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    private let assistant = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_990_777_001)), accessHash: nil, firstName: "AI", lastName: "Assistant", username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private func message(_ id: Int32, namespace: MessageId.Namespace = Namespaces.Message.Local, outgoing: Bool, flags: MessageFlags = [], peerId: PeerId? = nil, attributes: [MessageAttribute] = []) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[assistant.id] = assistant
        peers[me.id] = me
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId ?? assistant.id, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_793_673_600 + id % 1_000_000, flags: outgoing ? flags : flags.union(.Incoming), tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: outgoing ? me : assistant, text: outgoing ? "Summarize the channel" : "Here is the summary", attributes: attributes, media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private var assistantMode: ChatMode { .customChatContents(contents: AssistantContents(.aiAssistant(title: "Chat", status: "AI assistant"))) }

    func testAssistantPromptsAndAnswersAreAdmittedAsHistoryRows() {
        let mode = assistantMode
        XCTAssertTrue(ChatCompactChrome.localConversation(mode))
        for outgoing in [true, false] {
            let row = message(outgoing ? 1 : 2, outgoing: outgoing)
            XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(row, mode: mode), "outgoing=\(outgoing)")
            XCTAssertTrue(ChatCompactChrome.localMessage(row, mode: mode))
            XCTAssertEqual(ChatCompactChrome.historyPeer(row, chatPeerId: me.id, chatPeer: me, mode: mode)?.id, assistant.id, "outgoing=\(outgoing)")
        }
    }

    func testIncomingAssistantListAnswersReleaseTheTimestampSpace() {
        let contents = AssistantContents(.aiAssistant(title: "Chat", status: "AI assistant"))
        let mode = ChatMode.customChatContents(contents: contents)
        let answer = message(2, outgoing: false)
        let hidesTimestamp = ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: true)
        XCTAssertTrue(hidesTimestamp)
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: .history, isIncoming: true, isList: true))
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: false))
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(message(1, outgoing: true), mode: mode, isIncoming: false, isList: true))
        let draft = message(3, outgoing: false, attributes: [TypingDraftMessageAttribute(randomId: 3, canStop: false, keepOnStop: true, isStopped: false)])
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(draft, mode: mode, isIncoming: true, isList: true))
        contents.streaming = true
        XCTAssertFalse(ChatCompactChrome.hidesTimestamp(answer, mode: mode, isIncoming: true, isList: true))

        typealias Geometry = ChatCompactRowGeometry
        let text = Geometry.Body(size: CGSize(width: 30, height: 10), lastLine: nil, forcesLine: false)
        let right = Geometry.Right(date: CGSize(width: 38, height: 12), hidesDate: hidesTimestamp)
        let geometry = Geometry(.init(rowWidth: 300, isIncoming: true, sideButtons: 0, text: text, right: right, isList: true, listAvatarColumn: false))
        XCTAssertNil(geometry.rightFrames?.date)
        XCTAssertEqual(geometry.stampFrame.size, .zero)
        XCTAssertEqual(geometry.blockWidth, Geometry.listBlockWidth(rowWidth: 300, rightWidth: 0, avatarColumn: false))
        XCTAssertEqual(geometry.height, text.size.height + Geometry.listTopOffset * 2)
        XCTAssertGreaterThan(Geometry.rightFrames(right, isIncoming: true, isList: true, leading: 24).width, 24)
    }

    func testLiveTypingDraftsAreAdmittedInOrdinaryChats() {
        let draftId = MessageId(peerId: me.id, namespace: Namespaces.Message.Local, id: Int32.max - 50_000 - 7)
        let draft = message(draftId.id, outgoing: false, peerId: me.id, attributes: [TypingDraftMessageAttribute(randomId: 7, canStop: true, keepOnStop: false, isStopped: false)])
        XCTAssertEqual(draft.id, draftId)
        XCTAssertTrue(ChatCompactTextEntry.typingDraft(draft))
        XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(draft, mode: .history))
        XCTAssertFalse(ChatCompactTextEntry.admitsMessageId(message(8, outgoing: false, peerId: me.id), mode: .history))
    }

    func testOtherChatsKeepTheirMessageRules() {
        let history = ChatMode.history
        XCTAssertFalse(ChatCompactChrome.localConversation(history))
        XCTAssertFalse(ChatCompactChrome.localConversation(.customChatContents(contents: AssistantContents(.searchHashtag(hashtag: "lab", onlyMy: false)))))
        XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(message(1, namespace: Namespaces.Message.Cloud, outgoing: false), mode: history))
        XCTAssertFalse(ChatCompactTextEntry.admitsMessageId(message(2, outgoing: true), mode: history))
        XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(message(3, outgoing: true, flags: [.Unsent]), mode: history))
        XCTAssertFalse(ChatCompactTextEntry.admitsMessageId(message(4, namespace: Namespaces.Message.Cloud, outgoing: false), mode: .scheduled))
        XCTAssertNil(ChatCompactChrome.historyPeer(message(5, outgoing: false), chatPeerId: me.id, chatPeer: me, mode: history))
        let own = message(6, namespace: Namespaces.Message.Cloud, outgoing: false, peerId: me.id)
        XCTAssertEqual(ChatCompactChrome.historyPeer(own, chatPeerId: me.id, chatPeer: me, mode: history)?.id, me.id)
    }
}
