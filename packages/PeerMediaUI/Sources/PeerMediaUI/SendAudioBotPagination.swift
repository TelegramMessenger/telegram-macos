import SwiftSignalKit
import TelegramCore

private struct SendAudioBotPaginationState {
    var results: [ChatContextResult] = []
    var resultIds = Set<String>()
    var offsets = Set<String>()
    var offset = ""

    mutating func apply(_ collection: ChatContextResultCollection?) -> Bool {
        guard let collection else {
            return false
        }
        offsets.insert(offset)
        for result in collection.results where resultIds.insert(result.id).inserted {
            results.append(result)
        }
        if let nextOffset = collection.nextOffset, !nextOffset.isEmpty, !offsets.contains(nextOffset) {
            offset = nextOffset
            return false
        }
        return true
    }
}

public func sendAudioBotSearchResults(loadMore: Signal<Void, NoError>, request: @escaping (String) -> Signal<ChatContextResultCollection?, NoError>) -> Signal<[ChatContextResult], NoError> {
    peerMediaPaginate(
        loadMore: loadMore,
        initialState: SendAudioBotPaginationState(),
        currentOutput: { $0.results },
        request: { request($0.offset) },
        apply: { state, collection in state.apply(collection) }
    )
}
