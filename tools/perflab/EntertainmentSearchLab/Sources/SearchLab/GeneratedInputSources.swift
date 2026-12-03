import Foundation
import SwiftSignalKit
import Strings

final class InputSources {
    let value: Signal<[String], NoError>
    init(languages: [String]) { value = .single(languages) }
    public func searchEmoji(postbox: Postbox, engine: TelegramEngine, sharedContext: any SharedAccountContextProtocol, query: String, completeMatch: Bool, checkPrediction: Bool) -> Signal<[String], NoError> {
        return combineLatest(value, baseAppSettings(accountManager: sharedContext.accountManager)) |> mapToSignal { sources, settings in
            if settings.predictEmoji || !checkPrediction {
                let query = normalizedEmojiKeywordQuery(query)
                let emojis = query.emojis
                if !emojis.isEmpty, emojis.joined() == query.filter({ !$0.isWhitespace }) {
                    return .single(emojis.uniqueElements)
                }
                return searchEmojiKeywordMatches(query: query, languageCodes: sources, completeMatch: completeMatch, search: { language, query, completeMatch in
                    engine.stickers.searchEmojiKeywords(inputLanguageCode: language, query: query, completeMatch: completeMatch) |> map { entries in
                        entries.map { EmojiKeywordSearchEntry(keyword: $0.keyword, emoticons: $0.emoticons) }
                    }
                }) |> map { $0.isEmpty ? emojis : $0 }
            } else {
                return .single([])
            }
        }
    }
    
    

}
public extension Sequence where Iterator.Element: Hashable {
    var uniqueElements: [Iterator.Element] {
        return self.reduce([], { current, value in
            if current.contains(value) {
                return current
            } else {
                return current + [value]
            }
        })
    }
}
