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

public func sendAudioSearchResults<Track, ID: Hashable>(
    chats: Signal<[Track]?, NoError>,
    global: Signal<[Track], NoError>,
    id: KeyPath<Track, ID>
) -> Signal<(tracks: [Track], chatCount: Int)?, NoError> {
    combineLatest(global |> map(Optional.some), nil, chats, nil)
    |> deliverOnMainQueue
    |> map { global, chats -> (tracks: [Track], chatCount: Int)? in
        guard let chats, !chats.isEmpty || global != nil else {
            return nil
        }
        var seen = Set<ID>()
        var tracks = chats.filter { seen.insert($0[keyPath: id]).inserted }
        let chatCount = tracks.count
        for track in global ?? [] where seen.insert(track[keyPath: id]).inserted {
            tracks.append(track)
        }
        return (tracks, chatCount)
    }
    |> distinctUntilChanged(isEqual: { $0 == nil && $1 == nil })
}
