import SwiftSignalKit
import TelegramCore

private struct PeerMediaSearchPaginationState {
    var cursor: SearchMessagesState?
    var messages: [EngineRawMessage] = []

    mutating func apply(_ page: (SearchMessagesResult, SearchMessagesState)) -> Bool {
        cursor = page.1
        messages = page.0.messages
        return page.0.completed
    }
}

public func peerMediaSearchMessages(loadMore: Signal<Void, NoError>, request: @escaping (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> Signal<[EngineRawMessage]?, NoError> {
    peerMediaPaginate(
        loadMore: loadMore,
        initialState: PeerMediaSearchPaginationState(),
        initialOutput: { _ in nil },
        currentOutput: { $0.messages },
        request: { request($0.cursor) },
        apply: { state, page in state.apply(page) }
    )
}
