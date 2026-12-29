import SwiftSignalKit
import TelegramCore

public func peerMediaSearchMessages(loadMore: Signal<Void, NoError>, request: @escaping (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> Signal<[EngineRawMessage]?, NoError> {
    peerMediaPaginate(
        loadMore: loadMore,
        initialState: (cursor: SearchMessagesState?.none, messages: [EngineRawMessage]()),
        initialOutput: { _ in nil },
        currentOutput: { $0.messages },
        request: { request($0.cursor) },
        apply: { state, page in
            state = (page.1, page.0.messages)
            return page.0.completed
        }
    )
}
