import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore
import TelegramContext

private func extractAnchor(string: String) -> (String, String?) {
    guard let range = string.range(of: "#"), range.upperBound < string.endIndex else { return (string, nil) }
    let url = string[..<range.lowerBound]
    return (url.isEmpty ? string : String(url), String(string[range.upperBound...]))
}

private let refreshTimeout: Int32 = 60 * 60 * 12

func cachedFaqInstantPage(context: any AccountContextProtocol) -> Signal<SettingsSearchInAppLinkValue, NoError> {
    let faqUrl = localizedFaqUrl()
    let (cachedUrl, anchor) = extractAnchor(string: faqUrl)
    return (AppActions.perform(.settingsCachedInstantPage, context, cachedUrl) ?? .single(nil))
        |> mapToSignal { cachedInstantPage -> Signal<SettingsSearchInAppLinkValue, NoError> in
            let updated = SettingsHooks.shared.resolveInstantViewUrl(context.account, faqUrl)
                |> afterNext { result in
                    guard case let .instantView(_, webPage, _) = result.settingsSearchInAppLink, case let .Loaded(content) = webPage.content, let instantPage = content.instantPage else { return }
                    let complete: Signal<TelegramMediaWebpage, NoError> = instantPage.isComplete ? .single(webPage) : actualizedWebpage(account: context.account, webpage: webPage)
                    let _ = (complete |> mapToSignal { webPage -> Signal<Void, NoError> in
                        guard case let .Loaded(content) = webPage.content, content.instantPage?.isComplete == true else { return .complete() }
                        return AppActions.perform(.settingsUpdateCachedInstantPage, context, (cachedUrl, webPage)) ?? .complete()
                    }).start()
                }
            let now = Int32(Date.timeIntervalSinceReferenceDate)
            guard let cachedInstantPage, case let .Loaded(content) = cachedInstantPage.webPage.content, content.instantPage?.isComplete == true else { return updated }
            let current: Signal<SettingsSearchInAppLinkValue, NoError> = .single(SettingsHooks.shared.instantViewInAppLink(faqUrl, cachedInstantPage.webPage, anchor))
            return now > cachedInstantPage.timestamp + refreshTimeout ? current |> then(updated) : current
    }
}

func faqSearchableItems<Context: AccountContextProtocol>(context: Context) -> Signal<[SettingsSearchableItem<Context>], NoError> {
    return cachedFaqInstantPage(context: context)
        |> map { resolvedUrl -> [SettingsSearchableItem<Context>] in
            guard case let .instantView(_, webPage, _) = resolvedUrl.settingsSearchInAppLink, case let .Loaded(content) = webPage.content, let instantPage = content.instantPage else { return [] }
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
                AppActions.perform(.settingsOpenInstantView, context, (links[index].url, webPage, links[index].anchor))
            }
    }
}
