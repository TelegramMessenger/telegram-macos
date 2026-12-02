import Foundation
import SwiftSignalKit

extension GifHarness {
    func install() {
        let context = self.context
        let stateValue = self.stateValue
        let disposableDict = self.disposableDict
        let updateState: ((State) -> State) -> Void = { f in _ = stateValue.modify(f) }
        let updateSearchCommand: () -> Void = { [weak self] in self?.completedCount += 1 }
        var searchRequests = PanelSearchRequestTracker<AnyHashable>()
        let makeSearch:(State.TabEntryId?, String, String)->Void = { tab, query, nextOffset in
            let stableId: AnyHashable = tab?.stableId ?? State.Search.stableId
            if tab != nil && nextOffset.isEmpty && stateValue.with({ $0.entries[stableId] == nil }) {
                searchRequests.clearCompleted(stableId)
            }
            guard let request = searchRequests.begin(key: stableId, query: query, offset: nextOffset) else { return }
            var searchSignal = context.engine.stickers.searchGifs(query: query, nextOffset: nextOffset)
            if tab == nil && nextOffset.isEmpty {
                searchSignal = searchSignal |> delay(0.2, queue: .mainQueue())
            }
            let applyResult: (ChatContextResultCollection?) -> Void = { result in
                guard let completion = searchRequests.finish(request, nextOffset: result?.nextOffset) else { return }
                let entries = (result?.results ?? []).map { State.Entry(collection: nil, row: $0) }
                let id: (State.Entry) -> AnyHashable = { entry in
                    if case let .internalReference(value) = entry.row, let file = value.file {
                        return AnyHashable(file.fileId)
                    }
                    return AnyHashable(entry.row.id)
                }
                updateState { current in
                    var current = current
                    if tab == nil {
                        guard var search = current.search, search.request == query else { return current }
                        search.items = panelSearchAppendingUnique(search.items, entries, id: id)
                        search.nextOffset = completion.nextOffset
                        search.isLoading = false
                        current.search = search
                    } else {
                        var state = current.entries[stableId] ?? .init(items: [], nextOffset: nil)
                        state.items = panelSearchAppendingUnique(state.items, entries, id: id)
                        state.nextOffset = completion.nextOffset
                        current.entries[stableId] = state
                    }
                    return current
                }
                if tab == nil {
                    updateSearchCommand()
                }
            }
            disposableDict.set((searchSignal |> take(1) |> deliverOnMainQueue).start(next: applyResult, completed: {
                applyResult(nil)
            }), forKey: stableId)
        }

        let updateSearchState:(SearchState)->Void = { searchState in
            let query = searchState.state == .Focus ? searchState.request.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard stateValue.with({ $0.search?.request ?? "" }) != query else { return }
            searchRequests.reset(State.Search.stableId)
            disposableDict.set(nil, forKey: State.Search.stableId)
            updateState { current in
                var current = current
                current.search = query.isEmpty ? nil : .init(request: query, nextOffset: nil, items: [])
                return current
            }
            if query.isEmpty {
                updateSearchCommand()
            } else {
                makeSearch(nil, query, "")
            }
        }


        self.search = makeSearch
        self.update = updateSearchState
    }
}
