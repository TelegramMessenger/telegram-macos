import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

final class AutomaticBusinessMessageEditor: QueuedChatEditor {
    private final class PendingMessage {
        let disposable = MetaDisposable()
        var message: Message?
    }

    let history = QueuedChatHistory()
    private let queue: Queue
    private let context: any AccountContextProtocol
    private let shortcut: String
    private var shortcutId: Int32?
    private var sourceHistoryView: MessageHistoryView?
    private var pendingMessages: [PendingMessage] = []
    private var historyViewDisposable: Disposable?
    private var nextUpdateIsHoleFill = false

    init(queue: Queue, context: any AccountContextProtocol, shortcut: String, shortcutId: Int32?) {
        self.queue = queue
        self.context = context
        self.shortcut = shortcut
        self.shortcutId = shortcutId
        updateHistoryViewRequest()
    }

    deinit {
        pendingMessages.forEach { $0.disposable.dispose() }
        historyViewDisposable?.dispose()
    }

    private func updateHistoryViewRequest() {
        if let shortcutId {
            historyViewDisposable?.dispose()
            historyViewDisposable = (context.account.viewTracker.quickReplyMessagesViewForLocation(quickReplyId: shortcutId)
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
            })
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
        for message in pendingMessages.compactMap(\.message) where !entries.contains(where: { $0.message.stableId == message.stableId }) {
            entries.append(MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        history.publish(Self.historyView(entries.sorted { $0.message.index < $1.message.index }), type)
    }

    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
        Signal { [self] subscriber in
            let threadId = shortcutId.flatMap(Int64.init)
            _ = (TelegramCore.enqueueMessages(account: context.account, peerId: context.account.peerId, messages: messages.map { message in
                message.withUpdatedThreadId(threadId).withUpdatedAttributes {
                    $0.filter { !($0 is OutgoingQuickReplyMessageAttribute) } + [OutgoingQuickReplyMessageAttribute(shortcut: self.shortcut)]
                }
            })
            |> deliverOn(queue)).startStandalone(next: { [weak self] result in
                guard let self else { return }
                Self.deliverEnqueued(result, to: subscriber, startsShortcut: shortcutId == nil, track: track)
            })
            return EmptyDisposable
        }
    }

    private func track(_ id: MessageId) {
        let pendingMessage = PendingMessage()
        pendingMessages.append(pendingMessage)
        pendingMessage.disposable.set((context.account.postbox.messageView(id)
        |> deliverOn(queue)).startStrict(next: { [weak self, weak pendingMessage] messageView in
            guard let self, let pendingMessage else { return }
            pendingMessage.message = messageView.message
            if let message = messageView.message, message.id.namespace == Namespaces.Message.QuickReplyCloud, let threadId = message.threadId {
                shortcutId = Int32(clamping: threadId)
                updateHistoryViewRequest()
            } else {
                updateHistoryView(.Generic)
            }
        }))
    }

    static func deliverEnqueued(_ result: [MessageId?], to subscriber: Subscriber<[MessageId?], NoError>, startsShortcut: Bool, track: (MessageId) -> Void) {
        if startsShortcut { result.compactMap { $0 }.forEach(track) }
        subscriber.putNext(result)
        subscriber.putCompletion()
    }

    func deleteMessages(_ ids: [MessageId]) {
        _ = context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone()
    }
}
