#if DEBUG
import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import TelegramContext

final class ChatLoomDrawnAssistantLab: ChatCustomContentsProtocol {
    enum Lab: String, CaseIterable {
        case sideaction
        case activity
    }

    static func lab(_ tokens: Set<String>) -> Lab? {
        Lab.allCases.first { tokens.contains($0.rawValue) }
    }

    static func peerId(_ lab: Lab) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(lab == .sideaction ? 7_770_890 : 7_770_891))
    }

    static let count: Int32 = 30

    let kind: ChatCustomContentsKind
    let messageLimit: Int? = nil
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }
    let lab: Lab
    let peer: TelegramUser
    private let messages: [Message]
    private var activities: [MessageId: ChatCustomActivity] = [:]

    init(_ lab: Lab, accountPeerId: PeerId) {
        self.lab = lab
        self.kind = lab == .sideaction ? .aiAssistant(title: "Assistant Lab", status: "offline") : .htmlDemo(title: "Activity Lab", status: "offline")
        let peer = ChatBubbleLoomBench.user(Self.peerId(lab).id._internalGetInt64Value(), lab == .sideaction ? "Assistant" : "Activity", "Lab")
        self.peer = peer
        let me = TelegramUser(id: accountPeerId, accessHash: nil, firstName: "Lab", lastName: "User", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var result: [Message] = []
        var activities: [MessageId: ChatCustomActivity] = [:]
        for i in 1 ... Self.count {
            let id = MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: i)
            let step = lab == .sideaction ? (i % 2 == 1 ? 0 : 2) : Int((i - 1) % 3)
            let outgoing = step == 0
            var media: [Media] = []
            let text: String
            switch step {
            case 0:
                text = ChatBubbleCorpus.text(i)
            case 1:
                text = ""
                media = [TelegramMediaWidget(width: 0, height: 0, payload: Data())]
                activities[id] = Self.activity(i)
            default:
                text = "Answer \(i). " + ChatBubbleCorpus.text(i + 1) + (i % 4 == 0 ? "\n\nA second paragraph keeps the answer long enough to wrap onto several lines of the list layout." : "")
            }
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            peers[me.id] = me
            let entities = ChatBubbleCorpus.entities(text)
            let attributes: [MessageAttribute] = entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)]
            result.append(Message(stableId: 7_770_000 + UInt32(i) + (lab == .sideaction ? 0 : 1_000), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: ChatBubbleCorpus.timestamp(i), flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: outgoing ? me : peer, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]))
        }
        self.messages = result
        self.activities = activities
    }

    private static func activity(_ i: Int32) -> ChatCustomActivity {
        let start = ChatBubbleCorpus.timestamp(i)
        let steps: [ChatCustomActivity.Step] = [
            .init(icon: "🔍", title: "Searched the project for bubble layouts", detail: "14 results", start: start, end: start + 3, finished: true),
            .init(icon: "📄", title: "Read ChatLoomDrawnVisual.swift", detail: nil, start: start + 3, end: start + 5, finished: true),
            .init(icon: "🛠", title: "Ran the bubble lab", detail: "2 variants", start: start + 5, end: start + 41, finished: true, input: "chat.bubbles photo-drawn", output: "drawn=12 invalid=0")
        ]
        let state: ChatCustomActivity.State
        switch (i / 3) % 3 {
        case 0: state = .done
        case 1: state = .failed
        default: state = .stopped
        }
        let shown = Array(steps.prefix(1 + Int(i / 3) % steps.count))
        return ChatCustomActivity(state: state, headline: state == .done ? "Checked \(shown.count) things" : "Stopped after \(shown.count) steps", title: "Bubble lab task \(i)", start: start, end: start + 41, total: shown.count, steps: shown, canStop: false, canRetry: state != .done, hasDetails: true)
    }

    func seed(_ context: any AccountContextProtocol) {
        let peer = self.peer
        let semaphore = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction { transaction -> Void in
            transaction.updatePeersInternal([peer], update: { _, updated in updated })
        }.start(completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 5)
    }

    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> {
        let entries = messages.map {
            MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        let view = MessageHistoryView(tag: nil, namespaces: .just(Set([Namespaces.Message.Local])), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
        return .single((view, .Initial))
    }

    func sideAction(_ message: Message) -> ChatCustomSideAction? {
        guard message.flags.contains(.Incoming), !message.text.isEmpty else { return nil }
        var buttons = [
            ChatCustomSideAction.Button(symbol: "doc.on.doc", state: .ready, label: "Copy", invoke: {}),
            ChatCustomSideAction.Button(symbol: "arrowshape.turn.up.right.fill", state: .ready, label: "Forward", invoke: {})
        ]
        if message.id.id % 4 == 0 {
            buttons.append(ChatCustomSideAction.Button(symbol: "square.and.pencil", state: .done, label: "Edit", invoke: {}))
        } else if message.id.id % 6 == 2 {
            buttons.append(ChatCustomSideAction.Button(symbol: "arrow.clockwise", state: .unavailable, label: "Retry", invoke: {}))
        }
        return ChatCustomSideAction(buttons: buttons)
    }

    func activity(_ message: Message) -> ChatCustomActivity? {
        activities[message.id]
    }

    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
        return .single([])
    }

    func deleteMessages(ids: [EngineMessage.Id]) {
    }

    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {
    }

    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> {
        let set = Set(ids)
        return .single(messages.filter { set.contains($0.id) })
    }

    func loadMore() {
    }
}
#endif
