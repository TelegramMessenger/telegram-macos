import Foundation
import SwiftSignalKit

extension EmojiHarness {
    func fullSearchResults() -> Signal<EmojiPanelSearchData, NoError> {
        let mode = self.mode
        let context = self.context
        let initialState = CategoryState()
        let statePromise = self.statePromise
        let prepareQueue = Queue.mainQueue()
        let searchQueries = self.searchValue.get() |> map { $0.request.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased() } |> distinctUntilChanged
        let selectedCategories = Signal<EmojiSearchCategories.Group?, NoError>.single(initialState.selectedEmojiCategory) |> then(statePromise.get() |> map { $0.selectedEmojiCategory }) |> distinctUntilChanged
        let search = combineLatest(searchQueries, selectedCategories) |> deliverOnMainQueue |> mapToSignal { query, category -> Signal<EmojiPanelSearchData, NoError> in
            let includeCustomEmoji = mode == .emoji || mode == .stories
            if let category = category {
                if includeCustomEmoji {
                    return panelCustomEmojiSearch(engine: context.engine, query: nil, values: category.identifiers, languageCode: "")
                }
                return .single(.init(values: category.identifiers, isLoading: false))
            }
            if query.isEmpty {
                return .single(.init(values: nil, isLoading: false))
            }
            let results = EntertainmentUIHooks.shared.inputSource(context).searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: query, completeMatch: false, checkPrediction: false)
            |> distinctUntilChanged
            |> deliverOnMainQueue
            |> mapToSignal { values -> Signal<EmojiPanelSearchData, NoError> in
                if includeCustomEmoji {
                    return panelCustomEmojiSearch(engine: context.engine, query: query, values: values, languageCode: currentKeyboardLanguage())
                }
                return .single(.init(values: values, isLoading: false))
            }
            |> delay(0.15, queue: .mainQueue())
            return .single(.init(values: [], isLoading: true)) |> then(results)
        }


        return search
    }
    func searchResults() -> Signal<PanelEmojiSearchResult, NoError> {
        return fullSearchResults() |> map { PanelEmojiSearchResult(values: $0.values, isLoading: $0.isLoading) }
    }
}
