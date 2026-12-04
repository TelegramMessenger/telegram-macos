import Foundation
import SwiftSignalKit
import Strings

func stickerSearch(context: StickerContext, searchText: String, input: Signal<String, NoError>) -> Signal<([FoundStickerItem], Bool), NoError> {
    let emojiRelated: Signal<([FoundStickerItem], Bool), NoError>
                    emojiRelated = combineLatest(EntertainmentUIHooks.shared.inputSource(context).searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: searchText, completeMatch: searchText.count < 3, checkPrediction: false), input) |> mapToSignal { emojis, input in
                        let emoticons = panelSearchAppendingUnique([], emojis.map { $0.basicEmoji.0 }, id: { $0 })
                        return context.engine.stickers.searchStickers(query: searchText.isSingleEmoji ? nil : searchText, emoticon: emoticons, inputLanguageCode: input) |> map { ($0.items, $0.isFinalResult) }
                    }
    return emojiRelated
}
