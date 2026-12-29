import Foundation
import LoomCore
import Strings
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramContext
import TelegramLinks

func extractAnchor(string: String) -> (String, String?) {
    guard let range = string.range(of: "#"), range.upperBound < string.endIndex else { return (string, nil) }
    let url = string[..<range.lowerBound]
    return (url.isEmpty ? string : String(url), String(string[range.upperBound...]))
}

private let refreshTimeout: Int32 = 60 * 60 * 12

func cachedFaqInstantPage(context: any AccountContextProtocol) -> Signal<TelegramMediaWebpage?, NoError> {
    let faqUrl = localizedFaqUrl(), cachedUrl = extractAnchor(string: faqUrl).0
    let key = Int64(bitPattern: cachedUrl.persistentHashValue)
    return context.engine.cachedInstantPage(key, as: CachedInstantPage.self)
        |> mapToSignal { cachedInstantPage -> Signal<TelegramMediaWebpage?, NoError> in
            let updated = instantViewPage(account: context.account, url: faqUrl)
                |> afterNext { webPage in
                    guard let webPage, case let .Loaded(content) = webPage.content, let instantPage = content.instantPage else { return }
                    let complete: Signal<TelegramMediaWebpage, NoError> = instantPage.isComplete ? .single(webPage) : actualizedWebpage(account: context.account, webpage: webPage)
                    let _ = (complete |> mapToSignal { webPage -> Signal<Never, NoError> in
                        guard case let .Loaded(content) = webPage.content, content.instantPage?.isComplete == true else { return .complete() }
                        return context.engine.storeInstantPage(key, page: CachedInstantPage(webPage: webPage, timestamp: Int32(Date.timeIntervalSinceReferenceDate)))
                    }).start()
                }
            let now = Int32(Date.timeIntervalSinceReferenceDate)
            guard let cachedInstantPage, case let .Loaded(content) = cachedInstantPage.webPage.content, content.instantPage?.isComplete == true else { return updated }
            let current: Signal<TelegramMediaWebpage?, NoError> = .single(cachedInstantPage.webPage)
            return now > cachedInstantPage.timestamp + refreshTimeout ? current |> then(updated) : current
    }
}

func faqSearchableItems<Context: AccountContextProtocol>(context: Context) -> Signal<[SettingsSearchableItem<Context>], NoError> {
    return cachedFaqInstantPage(context: context)
        |> map { webPage -> [SettingsSearchableItem<Context>] in
            guard let webPage, case let .Loaded(content) = webPage.content, let instantPage = content.instantPage else { return [] }
            var questions: [Value] = []
            var links: [(url: String, anchor: String?)] = []
            var processingQuestions = false
            var currentSection: String?
            for block in instantPage._parse().blocks {
                guard processingQuestions else {
                    if case .blockQuote = block, questions.isEmpty {
                        processingQuestions = true
                    }
                    continue
                }
                switch block {
                case let .paragraph(text):
                    if case .bold = text {
                        currentSection = text.plainText
                    } else if case .concat = text {
                        processingQuestions = false
                    }
                case let .list(items, false):
                    guard let currentSection else { continue }
                    for case let .text(.url(text, url, _), _, _) in items {
                        let (_, anchor) = extractAnchor(string: url)
                        links.append((url, anchor))
                        questions.append(.record(["title": .string(text.plainText), "section": .string(currentSection), "anchor": anchor.map(Value.string) ?? .null]))
                    }
                default:
                    break
                }
            }
            return settingsSearchQuestions(questions) { context, index in
                guard links.indices.contains(index) else { return }
                AppActions.perform(.featureOpenInstantView, context, (links[index].url, webPage, links[index].anchor))
            }
    }
}
