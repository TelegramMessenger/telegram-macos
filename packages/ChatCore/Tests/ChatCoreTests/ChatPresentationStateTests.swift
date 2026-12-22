import AppKit
import XCTest
import ChatCore
import ChatModeTypes
import InputView
import Postbox
import TelegramCore

final class ChatPresentationStateTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(820))
    private func initial(_ mode: ChatMode = .history) -> ChatPresentationInterfaceState { .init(chatLocation: .peer(peerId), chatMode: mode) }
    private func message(_ id: Int32, version: UInt32, text: String = "") -> Message {
        Message(stableId: UInt32(id), stableVersion: version, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: nil, text: text, attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testHeaderPinAndEqualitySemantics() {
        let original = message(1, version: 0), equivalent = message(1, version: 0, text: "Different text")
        let revised = message(1, version: 1), another = message(2, version: 0)
        func withPin(_ s: ChatPresentationInterfaceState, _ pin: ChatPinnedMessage?) -> ChatPresentationInterfaceState {
            s.withUpdatedHeader(pinnedMessage: pin, accountPeer: nil, savedMessageTags: nil, displaySavedChatsAsTopics: false, attachItems: [], shortcuts: nil,
                                connectedBot: nil, playedMessageEffects: [], adMessage: nil, discussionGroupId: .unknown, peerStatus: nil, presence: nil,
                                monoforumState: nil, monoforumTopics: [], removePaidMessageFeeData: nil)
        }
        let pinned = ChatPinnedMessage(messageId: original.id, message: original, isLatest: true), state = withPin(initial(), pinned)
        XCTAssertEqual(state.pinnedMessageId, pinned); XCTAssertNil(withPin(state, nil).pinnedMessageId)

        let base = initial()
        XCTAssertEqual(base, initial()); XCTAssertEqual(base, base.updatedNotificationSettings(nil, mutedByDefault: true))
        for diff in [base.updatedHistory(count: 0, keyboard: nil), base.withUpdatedFreezeAccount(1, appealAddress: nil),
                     base.withUpdatedBasicActions((delete: false, forward: true)),
                     base.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "draft")), base.withSelectionState()] { XCTAssertNotEqual(base, diff) }
        let withKb = base.updatedHistory(count: nil, keyboard: original)
        XCTAssertEqual(withKb, withKb.updatedHistory(count: nil, keyboard: equivalent))
        for other in [revised, another, nil] { XCTAssertNotEqual(withKb, withKb.updatedHistory(count: nil, keyboard: other)) }

        let oldPin = ChatPinnedMessage(messageId: original.id, message: original, isLatest: false)
        XCTAssertEqual(oldPin, ChatPinnedMessage(messageId: original.id, message: equivalent, others: [another.id], isLatest: false))
        for (msg, latest) in [(revised as Message?, false), (nil, false), (original, true)] { XCTAssertNotEqual(oldPin, ChatPinnedMessage(messageId: original.id, message: msg, isLatest: latest)) }
    }

    func testTranslatedHashtagResolvesToOriginal() {
        func tags(_ text: String) -> [MessageTextEntity] {
            text.split(separator: " ").filter { $0.hasPrefix("#") }.map { tag in
                MessageTextEntity(range: text.utf16.distance(from: text.startIndex, to: tag.startIndex) ..< text.utf16.distance(from: text.startIndex, to: tag.endIndex), type: .Hashtag)
            }
        }
        func resolved(_ shown: String, _ original: String, _ translated: String) -> String {
            let attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: tags(original)),
                                                  TranslationMessageAttribute(text: translated, entities: tags(translated), toLang: "ru")]
            return ChatMessageEntities.originalHashtag(shown, in: message(1, version: 0, text: original).withUpdatedAttributes(attributes))
        }
        XCTAssertEqual(resolved("#ошибка", "🐞 Found #bug in #macOS", "🐞 В #macOS найдена #ошибка"), "#bug")
        XCTAssertEqual(resolved("#macOS", "🐞 Found #bug in #macOS", "🐞 В #macOS найдена #ошибка"), "#macOS")
        XCTAssertEqual(resolved("#ошибка", "#bug #fix", "#ошибка #исправить"), "#ошибка")
    }

    func testSelectionPrecedesPreviewAndPreservesFields() {
        _ = NSApplication.shared
        let first = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), second = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2)
        let state = initial(.preview).updatedHistory(count: 10, keyboard: nil).withUpdatedCanPinMessage(true)
        XCTAssertEqual(state.state, .block("")); XCTAssertNil(state.withUpdatedSelectedMessage(first).selectionState)
        let selected = state.withSelectedMessages([first, first, second])
        XCTAssertEqual(selected.state, .selecting); XCTAssertEqual(selected.selectionState?.selectedIds, [first, second])
        XCTAssertEqual(selected.withRemovedSelectedMessage(first).selectionState?.selectedIds, [second])
        XCTAssertEqual(selected.withToggledSelectedMessage(second).selectionState?.selectedIds, [first])
        XCTAssertEqual(selected.withoutSelectionState(), state); XCTAssertEqual(selected.historyCount, 10); XCTAssertTrue(selected.canPinMessage); XCTAssertNil(state.selectionState)
    }

    func testChatStateEqualityPreservesPresentationAndIgnoresCallbacks() {
        let gift = ChatState.AdditionAction(icon: .channel_gift, action: { _, _ in }), suggestion = ChatState.AdditionAction(icon: .monoforum_suggestion, action: { _, _ in })
        let news = ChatState.NewsChannelData(peerId: .init(0), title: "News", isMember: true, isMuted: false, isInNews: true)
        let setup: ChatState = .setup(.init(title: "Title", text: "Text", actionTitle: "Open", action: {}))
        let cases: [[ChatState]] = [
            [.normal], [.selecting], [.editing], [.recording(.init(autohold: true)), .recording(.init(autohold: false))],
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
