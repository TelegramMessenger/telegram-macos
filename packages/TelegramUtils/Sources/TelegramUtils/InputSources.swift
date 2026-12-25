import Foundation
import InAppSettings
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class InputSources {
    public static let shared = InputSources()
    private let _inputSource = Promise<[String]>(["en"])
    private var selectionObserver: NSObjectProtocol?

    public var value: Signal<[String], NoError> {
        _inputSource.set(Signal { subscriber in
            subscriber.putNext([Platform.current.input.keyboardLocale])
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.mainQueue()))
        return _inputSource.get() |> distinctUntilChanged
    }

    public func searchEmoji(postbox _: Postbox, engine: TelegramEngine, sharedContext: any SharedAccountContextProtocol, query: String, completeMatch: Bool, checkPrediction: Bool) -> Signal<[String], NoError> {
        combineLatest(value, baseAppSettings(accountManager: sharedContext.accountManager)) |> mapToSignal { sources, settings in
            guard settings.predictEmoji || !checkPrediction else { return .single([]) }
            let query = normalizedEmojiKeywordQuery(query)
            let emojis = query.emojis
            if !emojis.isEmpty, emojis.joined() == query.filter({ !$0.isWhitespace }) {
                return .single(emojis.uniqueElements)
            }
            return searchEmojiKeywordMatches(query: query, languageCodes: sources, completeMatch: completeMatch) { language, query, completeMatch in
                engine.stickers.searchEmojiKeywords(inputLanguageCode: language, query: query, completeMatch: completeMatch) |> map {
                    $0.map { EmojiKeywordSearchEntry(keyword: $0.keyword, emoticons: $0.emoticons) }
                }
            } |> map { $0.isEmpty ? emojis : $0 }
        }
    }

    public init() {
        selectionObserver = NotificationCenter.default.addObserver(forName: Platform.current.input.keyboardSelectionDidChange, object: nil, queue: nil) { [weak self] _ in
            self?._inputSource.set(.single(Platform.current.input.keyboardLanguages.uniqueElements))
        }
    }

    deinit {
        if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) }
    }
}
