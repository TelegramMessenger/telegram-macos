import InputDataUI
import TelegramCore
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

final class WelcomeMessageEditor: QueuedChatEditor {
    let history = QueuedChatHistory()
    private let queue: Queue
    private let context: any AccountContextProtocol
    private let peerId: EnginePeer.Id
    private let messageLimit: Int
    private var reservedMessageCount = 0

    private var historyViewDisposable: Disposable?
    private var refreshDisposable: Disposable?

    static func chat(context: any AccountContextProtocol, peerId: EnginePeer.Id) -> any ChatCustomContentsProtocol {
        let messageLimit = max(0, Int(context.appConfiguration.getGeneralValue("ephemeral_welcome_messages_max", orElse: 5)))
        return QueuedChatContents(kind: .welcomeMessages, messageLimit: messageLimit) {
            WelcomeMessageEditor(queue: $0, context: context, peerId: peerId, messageLimit: messageLimit)
        }
    }

    private init(queue: Queue, context: any AccountContextProtocol, peerId: EnginePeer.Id, messageLimit: Int) {
        self.queue = queue
        self.context = context
        self.peerId = peerId
        self.messageLimit = messageLimit

        self.historyViewDisposable = (context.account.viewTracker.welcomeMessagesViewForLocation(peerId: peerId)
        |> deliverOn(queue)).startStrict(next: { [weak self] view, update, _ in
            guard let self else {
                return
            }
            let updatedCount = view.entries.count
            if let previousCount = self.history.view?.entries.count, updatedCount > previousCount {
                self.reservedMessageCount = max(0, self.reservedMessageCount - (updatedCount - previousCount))
            }
            self.history.publish(view, update)
        })

        self.refreshDisposable = context.engine.messages.refreshWelcomeMessages(peerId: peerId).start()
    }

    deinit {
        self.historyViewDisposable?.dispose()
        self.refreshDisposable?.dispose()
    }

    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> {
        let availableCount = max(0, self.messageLimit - (self.history.view?.entries.count ?? 0) - self.reservedMessageCount)
        let acceptedMessages = Array(messages.prefix(availableCount))
        let rejectedCount = messages.count - acceptedMessages.count
        self.reservedMessageCount += acceptedMessages.count

        if rejectedCount != 0 {
            Queue.mainQueue().async {
                LoomAppUI.info(L.welcomeMessage.limitReached(self.messageLimit), for: self.context.window)
            }
        }

        guard !acceptedMessages.isEmpty else {
            return .single(Array(repeating: nil, count: messages.count))
        }

        return TelegramCore.enqueueWelcomeMessages(account: self.context.account, peerId: self.peerId, messages: acceptedMessages)
        |> deliverOn(self.queue)
        |> map { ids in
            self.reservedMessageCount = max(0, self.reservedMessageCount - ids.filter { $0 == nil }.count)
            return ids + Array(repeating: nil, count: rejectedCount)
        }
    }

    func deleteMessages(_ ids: [EngineMessage.Id]) {
        let _ = (self.context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: .forEveryone)
        |> then(self.context.engine.messages.refreshWelcomeMessages(peerId: self.peerId))).startStandalone()
    }
}
