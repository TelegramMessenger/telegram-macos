import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

final class AutomaticBusinessMessageEditor: QueuedChatEditor {
    let history = QueuedChatHistory()
    private let queue: Queue
    private let context: any AccountContextProtocol
    private let shortcut: String
    private var shortcutId: Int32?
    private var sourceHistoryView: MessageHistoryView?
    private var pendingMessages: [MessageId: Message] = [:]
    private let pendingDisposables = DisposableSet()
    private let historyViewDisposable = MetaDisposable()
    private var nextUpdateIsHoleFill = false

    init(queue: Queue, context: any AccountContextProtocol, shortcut: String, shortcutId: Int32?) {
        self.queue = queue
        self.context = context
        self.shortcut = shortcut
        self.shortcutId = shortcutId
        updateHistoryViewRequest()
    }

    deinit {
        pendingDisposables.dispose()
        historyViewDisposable.dispose()
    }

    private func updateHistoryViewRequest() {
        if let shortcutId {
            historyViewDisposable.set((context.account.viewTracker.quickReplyMessagesViewForLocation(quickReplyId: shortcutId)
            |> deliverOn(queue)).start(next: { [weak self] view, update, _ in
                guard let self else { return }
                if update == .FillHole {
                    nextUpdateIsHoleFill = true
                    updateHistoryViewRequest()
                    return
                }
                let type: ViewUpdateType = nextUpdateIsHoleFill ? .FillHole : .Generic
                nextUpdateIsHoleFill = false
                sourceHistoryView = view
                if !view.entries.contains(where: { $0.message.id.namespace == Namespaces.Message.QuickReplyCloud }) {
                    self.shortcutId = nil
                }
                updateHistoryView(type)
            }))
        } else if sourceHistoryView == nil {
            sourceHistoryView = Self.historyView([])
            updateHistoryView(.Initial)
        }
    }

    private static func historyView(_ entries: [MessageHistoryEntry]) -> MessageHistoryView {
        MessageHistoryView(tag: nil, namespaces: .just(Namespaces.Message.allQuickReply), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
    }

    private func updateHistoryView(_ type: ViewUpdateType) {
        var entries = sourceHistoryView?.entries ?? []
        for message in pendingMessages.values where !entries.contains(where: { $0.message.stableId == message.stableId }) {
            entries.append(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        history.publish(Self.historyView(entries.sorted { $0.message.index < $1.message.index }), type)
    }

    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
        let threadId = shortcutId.flatMap(Int64.init), attribute = OutgoingQuickReplyMessageAttribute(shortcut: shortcut)
        return Self.followed(TelegramCore.enqueueMessages(account: context.account, peerId: context.account.peerId, messages: messages.map { message in
            message.withUpdatedThreadId(threadId).withUpdatedAttributes { $0.filter { !($0 is OutgoingQuickReplyMessageAttribute) } + [attribute] }
        })
        |> deliverOn(queue), startsShortcut: { [weak self] in self?.shortcutId == nil }, track: { [weak self] in self?.track($0) })
    }

    static func followed(_ sent: Signal<[MessageId?], NoError>, startsShortcut: @escaping () -> Bool, track: @escaping (MessageId) -> Void) -> Signal<[MessageId?], NoError> {
        sent |> beforeNext { if startsShortcut() { $0.compactMap { $0 }.forEach(track) } }
    }

    private func track(_ id: MessageId) {
        pendingDisposables.add((context.account.postbox.messageView(id)
        |> deliverOn(queue)).startStrict(next: { [weak self] messageView in
            guard let self else { return }
            pendingMessages[id] = messageView.message
            if let message = messageView.message, message.id.namespace == Namespaces.Message.QuickReplyCloud, let threadId = message.threadId {
                shortcutId = Int32(clamping: threadId)
                updateHistoryViewRequest()
            } else {
                updateHistoryView(.Generic)
            }
        }))
    }

    func deleteMessages(_ ids: [MessageId]) {
        _ = context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone()
    }
}
