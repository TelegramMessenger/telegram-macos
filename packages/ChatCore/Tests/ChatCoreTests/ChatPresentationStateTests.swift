import XCTest
import ChatCore
import ChatModeTypes
import InputView
import TelegramCore

func chatTestMessage(_ id: Int32, in peerId: EnginePeer.Id, version: UInt32 = 0, text: String = "", topic: EngineRawMessage.AssociatedThreadInfo? = nil,
                     media: [EngineRawMedia] = [], stableId: UInt32? = nil, group: Int64? = nil) -> EngineRawMessage {
    EngineRawMessage(stableId: stableId ?? UInt32(id), stableVersion: version, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil, groupingKey: group, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
            forwardInfo: nil, author: nil, text: text, attributes: [], media: media, peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(),
            associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: topic, associatedStories: [:])
}

final class ChatPresentationStateTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(820))
    private func initial(_ mode: ChatMode = .history) -> ChatPresentationInterfaceState { .init(chatLocation: .peer(peerId), chatMode: mode) }

    func testHeaderPinAndEqualitySemantics() {
        let original = chatTestMessage(1, in: peerId), equivalent = chatTestMessage(1, in: peerId, text: "Different text")
        let revised = chatTestMessage(1, in: peerId, version: 1), another = chatTestMessage(2, in: peerId)
        let pinned = ChatPinnedMessage(messageId: original.id, message: original, isLatest: true), state = initial().updatingHeader { $0.pinnedMessageId = pinned }
        XCTAssertEqual(state.pinnedMessageId, pinned); XCTAssertNil(state.updatingHeader { $0.pinnedMessageId = nil }.pinnedMessageId)

        let base = initial()
        XCTAssertEqual(base, initial()); XCTAssertEqual(base, base.updatingHeader { $0.mutedByDefault = true })
        for diff in [base.updatedHistory(count: 0, keyboard: nil), base.updatingHeader { $0.canPinMessage = true }, base.withUpdatedFreezeAccount(1, appealAddress: nil),
                     base.withUpdatedBasicActions((delete: false, forward: true)),
                     base.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "draft")), base.withSelectionState()] { XCTAssertNotEqual(base, diff) }
        let withKb = base.updatedHistory(count: nil, keyboard: original)
        XCTAssertEqual(withKb, withKb.updatedHistory(count: nil, keyboard: equivalent))
        for other in [revised, another, nil] { XCTAssertNotEqual(withKb, withKb.updatedHistory(count: nil, keyboard: other)) }

        let oldPin = ChatPinnedMessage(messageId: original.id, message: original, isLatest: false)
        XCTAssertEqual(oldPin, ChatPinnedMessage(messageId: original.id, message: equivalent, others: [another.id], isLatest: false))
        for (msg, latest) in [(revised as EngineRawMessage?, false), (nil, false), (original, true)] { XCTAssertNotEqual(oldPin, ChatPinnedMessage(messageId: original.id, message: msg, isLatest: latest)) }
    }

    func testForumComposerFollowsTheClosedTopics() {
        func state(general: Bool = false, reply: Bool? = nil, rights: TelegramChatAdminRightsFlags? = nil, status: TelegramChannelParticipationStatus = .member, monoforum: Bool = false) -> ChatState {
            let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3))
            let peer = TelegramChannel(id: id, accessHash: nil, title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: .group(.init(flags: [])), flags: monoforum ? .isMonoforum : .isForum,
                                       restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                       profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            let replied = reply.map { chatTestMessage(1, in: id, topic: .init(title: "Topic", icon: nil, iconColor: 0, isClosed: $0)) }
            return ChatPresentationInterfaceState(chatLocation: .peer(id), chatMode: .history)
                .updatingHeader { ($0.peer, $0.isGeneralTopicClosed) = (peer, general) }
                .updatedInterfaceState { $0.withUpdatedReplyMessageId(replied.map { .init(messageId: $0.id, quote: nil, innerSubject: nil) }).withUpdatedReplyMessage(replied) }.state
        }
        func isRestricted(_ state: ChatState) -> Bool { if case .restricted = state { return true }; return false }
        XCTAssertEqual(state(), .normal)
        XCTAssertTrue(isRestricted(state(general: true)) && isRestricted(state(general: true, rights: .canDeleteMessages)))
        XCTAssertEqual(state(general: true, rights: .canManageTopics), .normal)
        XCTAssertEqual(state(general: true, reply: false), .normal)
        XCTAssertTrue(isRestricted(state(reply: true)))
        XCTAssertEqual(state(reply: true, rights: .canManageTopics), .normal)
        XCTAssertFalse(isRestricted(state(general: true, status: .left)))
        XCTAssertTrue(isRestricted(state(rights: .canManageDirect, monoforum: true)))
        XCTAssertEqual(state(reply: false, rights: .canManageDirect, monoforum: true), .normal)
    }

    func testTranslatedHashtagResolvesToOriginal() {
        func tags(_ text: String, spoilers: [Range<Int>] = []) -> [MessageTextEntity] {
            text.split(separator: " ").filter { $0.hasPrefix("#") }.map { tag in
                MessageTextEntity(range: text.utf16.distance(from: text.startIndex, to: tag.startIndex) ..< text.utf16.distance(from: text.startIndex, to: tag.endIndex), type: .Hashtag)
            } + spoilers.map { MessageTextEntity(range: $0, type: .Spoiler) }
        }
        func resolved(_ shown: String, _ original: String, _ translated: String, spoilers: [Range<Int>] = []) -> String {
            let attributes: [EngineMessage.Attribute] = [TextEntitiesMessageAttribute(entities: tags(original, spoilers: spoilers)),
                                                  TranslationMessageAttribute(text: translated, entities: tags(translated), toLang: "ru")]
            return ChatMessageEntities.originalHashtag(shown, in: EngineMessage(chatTestMessage(1, in: peerId, text: original).withUpdatedAttributes(attributes)))
        }
        XCTAssertEqual(resolved("#ошибка", "🐞 Found #bug in #macOS", "🐞 В #macOS найдена #ошибка"), "#bug")
        XCTAssertEqual(resolved("#macOS", "🐞 Found #bug in #macOS", "🐞 В #macOS найдена #ошибка"), "#macOS")
        XCTAssertEqual(resolved("#ошибка", "#bug #fix", "#ошибка #исправить"), "#ошибка")
        XCTAssertEqual(resolved("#ошибка", "#bug #bug", "#bug #ошибка"), "#bug")
        XCTAssertEqual(resolved("#ошибка", "#bug #bug #macOS #issue", "#bug #macOS #ошибка"), "#ошибка")
        XCTAssertEqual(resolved("#ошибка", "#bug #secret", "#bug #ошибка", spoilers: [5 ..< 12]), "#ошибка")
        let outside = [-2 ..< 2, 3 ..< 40].map { MessageTextEntity(range: $0, type: .Hashtag) }
        let attributes: [EngineMessage.Attribute] = [TextEntitiesMessageAttribute(entities: outside), TranslationMessageAttribute(text: "#ошибка", entities: outside, toLang: "ru")]
        XCTAssertEqual(ChatMessageEntities.originalHashtag("#ошибка", in: EngineMessage(chatTestMessage(1, in: peerId, text: "#bug").withUpdatedAttributes(attributes))), "#ошибка")
    }

    func testSelectionPrecedesPreviewAndPreservesFields() {
        let first = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), second = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2)
        let state = initial(.preview).updatedHistory(count: 10, keyboard: nil).updatingHeader { $0.canPinMessage = true }
        XCTAssertEqual(state.state, .block("")); XCTAssertNil(state.withUpdatedSelectedMessage(first).selectionState)
        let selected = state.withSelectedMessages([first, first, second])
        XCTAssertEqual(selected.state, .selecting); XCTAssertEqual(selected.selectionState, .init(selectedIds: [first, second], lastSelectedId: first))
        XCTAssertEqual(selected.withRemovedSelectedMessage(first).selectionState?.selectedIds, [second])
        XCTAssertEqual(selected.withToggledSelectedMessage(second).selectionState?.selectedIds, [first])
        XCTAssertEqual(selected.withoutSelectionState(), state); XCTAssertEqual(selected.historyCount, 10); XCTAssertTrue(selected.canPinMessage); XCTAssertNil(state.selectionState)
    }

    private final class Recording: ChatRecordingHandle {}

    func testChatStateEqualityPreservesPresentationAndIgnoresCallbacks() {
        let gift = ChatState.AdditionAction(icon: .channel_gift, action: { _, _ in }), suggestion = ChatState.AdditionAction(icon: .monoforum_suggestion, action: { _, _ in })
        let news = ChatState.NewsChannelData(peerId: .init(0), title: "News", isMember: true, isMuted: false, isInNews: true)
        let setup: ChatState = .setup(.init(title: "Title", text: "Text", actionTitle: "Open", action: {}))
        let cases: [[ChatState]] = [
            [.normal], [.selecting], [.editing], [.recording(Recording()), .recording(Recording())],
            [.block("A")], [.block("B")], [.restricted("A")], [.restricted("B")], [.frozen({ _ in }), .frozen({ _ in })],
            [.action("A", { _ in }, right: nil, left: nil), .action("A", { _ in }, right: gift, left: suggestion),
             .action("A", { _ in }, right: gift, left: nil), .action("A", { _ in }, right: nil, left: gift)],
            [.action("B", { _ in }, right: nil, left: nil)], [.action("A", { _ in }, right: nil, left: nil, accent: true)],
            [.newsChannel(news, right: gift, left: nil)], [.newsChannel(news, right: suggestion, left: nil)], [.newsChannel(news, right: nil, left: gift)],
            [.botStart("A", { _ in }), .botStart("A", { _ in })], [.botStart("B", { _ in })],
            [setup, .setup(.init(title: "Title", text: "Text", actionTitle: "Open", action: {}))],
            [.setup(.init(title: "Title", text: "Text", progress: 0.5, actionTitle: "Open", action: {}))]
        ]
        for (i, left) in cases.enumerated() { for (j, right) in cases.enumerated() {
            for lhs in left { for rhs in right { XCTAssertEqual(lhs == rhs, i == j) } }
        } }
    }
}
