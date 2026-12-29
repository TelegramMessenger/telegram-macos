import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

final class AutomaticBusinessMessageEditor: QueuedChatEditor {
    private final class PendingMessage {
        let disposable = MetaDisposable()
        var message: EngineRawMessage?
    }

    let history = QueuedChatHistory()
    private let queue: Queue
    private let context: any AccountContextProtocol
    private let shortcut: String
    private var shortcutId: Int32?
    private var sourceHistoryView: EngineRawMessageHistoryView?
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
            historyViewDisposable = (context.engine.messages.history(location: .peer(peerId: context.account.peerId, threadId: nil), anchor: .quickReply(shortcutId), count: 0)
            |> deliverOn(queue)).start(next: { [weak self] history in
                guard let self else { return }
                if history.updateType == .FillHole {
                    nextUpdateIsHoleFill = true
                    updateHistoryViewRequest()
                    return
                }
                let type: EngineViewUpdateType = nextUpdateIsHoleFill ? .FillHole : .Generic
                nextUpdateIsHoleFill = false
                sourceHistoryView = history.view
                if !history.view.entries.contains(where: { $0.message.id.namespace == Namespaces.Message.QuickReplyCloud }) {
                    self.shortcutId = nil
                }
                updateHistoryView(type)
            })
        } else if sourceHistoryView == nil {
            sourceHistoryView = Self.historyView([])
            updateHistoryView(.Initial)
        }
    }

    private static func historyView(_ entries: [EngineRawMessageHistoryEntry]) -> EngineRawMessageHistoryView {
        EngineRawMessageHistoryView(tag: nil, namespaces: .just(Namespaces.Message.allQuickReply), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
    }

    private func updateHistoryView(_ type: EngineViewUpdateType) {
        var entries = sourceHistoryView?.entries ?? []
        for message in pendingMessages.compactMap(\.message) where !entries.contains(where: { $0.message.stableId == message.stableId }) {
            entries.append(EngineRawMessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        history.publish(Self.historyView(entries.sorted { $0.message.index < $1.message.index }), type)
    }

    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> {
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

    private func track(_ id: EngineMessage.Id) {
        let pendingMessage = PendingMessage()
        pendingMessages.append(pendingMessage)
        pendingMessage.disposable.set((context.engine.messages.trackMessage(id: id)
        |> deliverOn(queue)).startStrict(next: { [weak self, weak pendingMessage] message in
            guard let self, let pendingMessage else { return }
            pendingMessage.message = message?._asMessage()
            if let message, message.id.namespace == Namespaces.Message.QuickReplyCloud, let threadId = message.threadId {
                shortcutId = Int32(clamping: threadId)
                updateHistoryViewRequest()
            } else {
                updateHistoryView(.Generic)
            }
        }))
    }

    static func deliverEnqueued(_ result: [EngineMessage.Id?], to subscriber: Subscriber<[EngineMessage.Id?], NoError>, startsShortcut: Bool, track: (EngineMessage.Id) -> Void) {
        if startsShortcut { result.compactMap { $0 }.forEach(track) }
        subscriber.putNext(result)
        subscriber.putCompletion()
    }

    func deleteMessages(_ ids: [EngineMessage.Id]) {
        _ = context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone()
    }
}
