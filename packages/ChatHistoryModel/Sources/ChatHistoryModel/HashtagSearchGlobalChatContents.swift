import SwiftSignalKit
import TelegramCore
import TelegramContext
import ChatModeTypes
import HiddenChats

private func hashtagSearchVisibleResult(_ result: (SearchMessagesResult, SearchMessagesState), account: Account) -> (SearchMessagesResult, SearchMessagesState) {
    let visibility = HiddenChatsContext.context(for: account).current
    let messages = result.0.messages.filter { visibility.isVisible($0.id.peerId) }
    guard messages.count != result.0.messages.count else { return result }
    let removed = Int32(result.0.messages.count - messages.count)
    return (SearchMessagesResult(messages: messages, readStates: result.0.readStates, threadInfo: result.0.threadInfo, totalCount: max(0, result.0.totalCount - removed), completed: result.0.completed), result.1)
}

func hashtagSearchHistoryView(_ messages: [EngineRawMessage]) -> EngineRawMessageHistoryView {
    let entries = messages.reversed()
        .map { EngineRawMessageHistoryEntry(message: $0, isRead: false, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)) }
        .sorted { $0.message.index < $1.message.index }
    return EngineRawMessageHistoryView(tag: nil, namespaces: .just([Namespaces.Message.Cloud]), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
}

public final class HashtagSearchGlobalChatContents: ChatCustomContentsProtocol {
    private final class Impl {
        let queue: Queue
        let context: any AccountContextProtocol
        private let query: String
        private let onlyMy: Bool
        private var currentSearchState: (SearchMessagesResult, SearchMessagesState)?
        private(set) var mergedHistoryView: EngineRawMessageHistoryView?
        private var historyViewDisposable: Disposable?
        let historyViewStream = ValuePipe<(EngineRawMessageHistoryView, EngineViewUpdateType)>()
        var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in } {
            didSet { if let state = currentSearchState { hashtagSearchResultsUpdate(state) } }
        }

        init(queue: Queue, context: any AccountContextProtocol, query: String, onlyMy: Bool, initialState: (SearchMessagesResult, SearchMessagesState)?) {
            self.queue = queue
            self.context = context
            self.query = query
            self.onlyMy = onlyMy
            let visibleInitialState = initialState.map { hashtagSearchVisibleResult($0, account: context.account) }
            self.currentSearchState = visibleInitialState
            if let visibleInitialState {
                updateHistoryView(messages: visibleInitialState.0.messages, type: .Initial)
            } else {
                historyViewDisposable = search(from: nil).start(next: { [weak self] in self?.finishSearch($0, type: .Initial) })
            }
        }

        deinit { historyViewDisposable?.dispose() }

        private func search(from state: SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError> {
            let signal = onlyMy
                ? context.engine.messages.searchMessages(location: .general(scope: .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil), query: "#\(query)", state: state)
                : context.engine.messages.searchHashtagPosts(hashtag: query, state: state)
            let account = context.account
            return signal |> map { hashtagSearchVisibleResult($0, account: account) } |> deliverOn(queue)
        }

        private func updateHistoryView(messages: [EngineRawMessage], type: EngineViewUpdateType) {
            let history = hashtagSearchHistoryView(messages)
            mergedHistoryView = history
            historyViewStream.putNext((history, type))
        }

        private func finishSearch(_ result: (SearchMessagesResult, SearchMessagesState), type: EngineViewUpdateType) {
            updateHistoryView(messages: result.0.messages, type: type)
            currentSearchState = result
            Queue.mainQueue().async { self.hashtagSearchResultsUpdate(result) }
            historyViewDisposable?.dispose()
            historyViewDisposable = nil
        }

        func loadMore() {
            guard historyViewDisposable == nil, let currentSearchState else { return }
            historyViewDisposable = search(from: currentSearchState.1).startStrict(next: { [weak self] in self?.finishSearch($0, type: .FillHole) })
        }

        func messagesAtIds(_ ids: [EngineMessage.Id], album: Bool) -> Signal<[EngineRawMessage], NoError> {
            let messages = mergedHistoryView?.entries.map(\.message) ?? []
            return .single(selectedMessagesWithAlbums(from: messages, ids: ids, includeAlbums: album, id: \.id, groupId: \.groupingKey))
        }
    }

    public var kind: ChatCustomContentsKind
    public var messageLimit: Int? { nil }
    private let impl: QueueLocalObject<Impl>

    public var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> {
        impl.signalWith { impl, subscriber in
            if let merged = impl.mergedHistoryView { subscriber.putNext((merged, .Initial)) }
            return impl.historyViewStream.signal().start(next: subscriber.putNext)
        }
    }

    public var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in } {
        didSet { impl.with { $0.hashtagSearchResultsUpdate = self.hashtagSearchResultsUpdate } }
    }

    public init(context: any AccountContextProtocol, kind: ChatCustomContentsKind, query: String, onlyMy: Bool, initialState: (SearchMessagesResult, SearchMessagesState)?) {
        self.kind = kind
        let queue = Queue()
        self.impl = QueueLocalObject(queue: queue) {
            Impl(queue: queue, context: context, query: query, onlyMy: onlyMy, initialState: initialState)
        }
    }

    public func deleteMessages(ids: [EngineMessage.Id]) {}
    public func loadMore() { impl.with { $0.loadMore() } }
    public func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> { .complete() }

    public func messagesAtIds(_ ids: [EngineMessage.Id], album: Bool) -> Signal<[EngineRawMessage], NoError> {
        impl.signalWith { impl, subscriber in
            impl.messagesAtIds(ids, album: album).startStandalone(next: {
                subscriber.putNext($0)
                subscriber.putCompletion()
            })
        }
    }
}
