import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

final class AutomaticBusinessMessageEditor: QueuedChatEditor {
    let history = QueuedChatHistory()
    private let queue: Queue
    private let context: any AccountContextProtocol
    private let shortcut: String
    private var shortcutId: Int32?
    private var sourceHistoryView: EngineRawMessageHistoryView?
    private var pendingMessages: [EngineMessage.Id: EngineRawMessage] = [:]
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
            historyViewDisposable.set((context.engine.messages.history(location: .peer(peerId: context.account.peerId, threadId: nil), anchor: .quickReply(shortcutId), count: 0)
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
            }))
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
        for message in pendingMessages.values where !entries.contains(where: { $0.message.stableId == message.stableId }) {
            entries.append(EngineRawMessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        history.publish(Self.historyView(entries.sorted { $0.message.index < $1.message.index }), type)
    }

    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> {
        let threadId = shortcutId.flatMap(Int64.init), attribute = OutgoingQuickReplyMessageAttribute(shortcut: shortcut)
        return Self.followed(TelegramCore.enqueueMessages(account: context.account, peerId: context.account.peerId, messages: messages.map { message in
            message.withUpdatedThreadId(threadId).withUpdatedAttributes { $0.filter { !($0 is OutgoingQuickReplyMessageAttribute) } + [attribute] }
        })
        |> deliverOn(queue), startsShortcut: { [weak self] in self?.shortcutId == nil }, track: { [weak self] in self?.track($0) })
    }

    static func followed(_ sent: Signal<[EngineMessage.Id?], NoError>, startsShortcut: @escaping () -> Bool, track: @escaping (EngineMessage.Id) -> Void) -> Signal<[EngineMessage.Id?], NoError> {
        sent |> beforeNext { if startsShortcut() { $0.compactMap { $0 }.forEach(track) } }
    }

    private func track(_ id: EngineMessage.Id) {
        pendingDisposables.add((context.engine.messages.trackMessage(id: id)
        |> deliverOn(queue)).startStrict(next: { [weak self] message in
            guard let self else { return }
            pendingMessages[id] = message?._asMessage()
            if let message, message.id.namespace == Namespaces.Message.QuickReplyCloud, let threadId = message.threadId {
                shortcutId = Int32(clamping: threadId)
                updateHistoryViewRequest()
            } else {
                updateHistoryView(.Generic)
            }
        }))
    }

    func deleteMessages(_ ids: [EngineMessage.Id]) {
        _ = context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone).startStandalone()
    }
}
