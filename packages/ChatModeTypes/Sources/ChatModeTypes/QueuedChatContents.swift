import SwiftSignalKit
import TelegramCore

public protocol QueuedChatEditor: AnyObject {
    var history: QueuedChatHistory { get }
    func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError>
    func deleteMessages(_ ids: [EngineMessage.Id])
}

public final class QueuedChatHistory {
    public private(set) var view: EngineRawMessageHistoryView?
    fileprivate let updates = ValuePipe<(EngineRawMessageHistoryView, EngineViewUpdateType)>()

    public init() {}

    public func publish(_ view: EngineRawMessageHistoryView, _ type: EngineViewUpdateType) {
        self.view = view
        updates.putNext((view, type))
    }
}

public final class QueuedChatContents<Editor: QueuedChatEditor>: ChatCustomContentsProtocol {
    public let kind: ChatCustomContentsKind
    public let messageLimit: Int?
    private let editor: QueueLocalObject<Editor>

    public init(kind: ChatCustomContentsKind, messageLimit: Int, editor: @escaping (Queue) -> Editor) {
        self.kind = kind
        self.messageLimit = messageLimit
        let queue = Queue()
        self.editor = QueueLocalObject(queue: queue) { editor(queue) }
    }

    public var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> {
        editor.signalWith { editor, subscriber in
            if let view = editor.history.view { subscriber.putNext((view, .Initial)) }
            return editor.history.updates.signal().start(next: subscriber.putNext)
        }
    }

    public func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> {
        editor.signalWith { editor, subscriber in
            editor.enqueueMessages(messages).startStandalone(next: { ids in
                subscriber.putNext(ids)
                subscriber.putCompletion()
            })
        }
    }

    public func deleteMessages(ids: [EngineMessage.Id]) { editor.with { $0.deleteMessages(ids) } }

    public func messagesAtIds(_ ids: [EngineMessage.Id], album: Bool) -> Signal<[EngineRawMessage], NoError> {
        editor.signalWith { editor, subscriber in
            subscriber.putNext(customChatMessages(editor.history.view?.entries.map(\.message) ?? [], ids: ids, album: album, id: \.id, grouping: \.groupingKey))
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }

    public func loadMore() {}
}
