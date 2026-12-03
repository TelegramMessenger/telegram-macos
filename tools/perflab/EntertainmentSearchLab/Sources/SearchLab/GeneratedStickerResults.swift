import Foundation
import SwiftSignalKit
import Strings

func stickerResults(context: StickerContext, query: String, category: EmojiCategory? = nil) -> Signal<StickerPacksUpdateData, NoError> {
    let values: (String, Position, EmojiCategory?) = (query, .initial, category)
    let searchText = query
    let mode = 0
    let prepareQueue = Queue.mainQueue()
    let statePromise = ValuePromise(CategoryState(selectedEmojiCategory: category))
    let premiumStickers: Signal<[File], NoError> = .single([])
                let searchLocal: Signal<FoundStickerSets?, NoError>
                let searchRemote: Signal<FoundStickerSets?, NoError>
                let emojiRelated: Signal<([FoundStickerItem], Bool), NoError>
                if let category = values.2, category.kind != .premium {
                    searchLocal = .single(nil)
                    searchRemote = .single(nil)
                    emojiRelated = context.engine.stickers.searchStickers(category: category) |> map { ($0.items, $0.isFinalResult) }
                } else {
                    searchLocal = context.engine.stickers.searchStickerSets(query: searchText) |> map(Optional.init)
                    searchRemote = .single(nil) |> then(context.engine.stickers.searchStickerSetsRemotely(query: searchText) |> delay(0.2, queue: prepareQueue) |> map(Optional.init))
                    let input: Signal<String, NoError> = Signal { subscriber in
                        subscriber.putNext(currentKeyboardLanguage())
                        subscriber.putCompletion()
                        return EmptyDisposable
                    } |> runOn(.mainQueue())
                    emojiRelated = combineLatest(EntertainmentUIHooks.shared.inputSource(context).searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: searchText, completeMatch: searchText.count < 3, checkPrediction: false), input) |> mapToSignal { emojis, input in
                        let emoticons = panelSearchAppendingUnique([], emojis.map { $0.basicEmoji.0 }, id: { $0 })
                        return context.engine.stickers.searchStickers(query: searchText.isSingleEmoji ? nil : searchText, emoticon: emoticons, inputLanguageCode: input) |> map { ($0.items, $0.isFinalResult) }
                    }
                }
                let relatedResults = Signal<([FoundStickerItem], Bool), NoError>.single(([], false)) |> then(emojiRelated |> delay(0.15, queue: prepareQueue))

                return combineLatest(searchLocal, searchRemote, relatedResults, statePromise.get(), premiumStickers) |> map { local, remote, emojiRelated, state, premiumStickers in
                    var value = FoundStickerSets()
                    if let local = local {
                        value = value.merge(with: local)
                    }
                    if let remote = remote {
                        value = value.merge(with: remote)
                    }
                    
                    let searchData = StickerPacksSearchData(sets: value, loading: (values.2 == nil ? remote == nil || !emojiRelated.1 : !emojiRelated.1) && value.entries.isEmpty && emojiRelated.0.isEmpty && premiumStickers.isEmpty, basicFeaturedCount: 0, emojiRelated: emojiRelated.0, premiumStickers: premiumStickers)
                    return StickerPacksUpdateData(view: nil, update: .generic(animated: true, scrollToTop: nil), specificPack: nil, searchData: searchData, hasUnread: false, featured: [], mode: mode, state: state)
                }
}
