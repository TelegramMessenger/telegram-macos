import Foundation
import SwiftSignalKit

extension EmojiHarness {
    func stickerInputs() -> Signal<(String, Position, EmojiCategory?), NoError> {
        let initialState = CategoryState()
        let statePromise = self.statePromise
        let prepareQueue = Queue.mainQueue()
        let searchQueries = self.searchValue.get() |> map { $0.request.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased() } |> distinctUntilChanged
        let selectedCategories = Signal<EmojiSearchCategories.Group?, NoError>.single(initialState.selectedEmojiCategory) |> then(statePromise.get() |> map { $0.selectedEmojiCategory }) |> distinctUntilChanged
        let positionedSearchInputs = combineLatest(queue: prepareQueue, searchQueries, self.position.get(), selectedCategories) |> map { query, position, category -> (String, StickerPacksScrollState, EmojiSearchCategories.Group?) in
            return (query, query.isEmpty && category == nil ? position : .initial, category)
        }
        let searchInputs = positionedSearchInputs |> distinctUntilChanged(isEqual: { previous, next in
            return previous.0 == next.0 && previous.1 == next.1 && previous.2 == next.2
        })

        return searchInputs
    }
}
