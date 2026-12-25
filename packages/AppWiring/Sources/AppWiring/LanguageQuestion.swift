import InputDataUI
import Localization
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramUtils

private let headerKey = "Suggest.Localization.Header", otherKey = "Suggest.Localization.Other"

struct LanguageSuggestion {
    let code: String, languages: [LocalizationInfo], header: String, other: String
}

func suggestedLanguage(_ entries: Signal<SuggestedLocalizationEntry?, NoError>, system: String, current: @escaping () -> String,
                       suggestion: @escaping (String) -> Signal<LanguageSuggestion, NoError>) -> Signal<LanguageSuggestion, NoError> {
    entries |> mapToSignal { entry -> Signal<LanguageSuggestion, NoError> in
        let current = current()
        guard !["en", current].contains(system), entry?.isSeen != true, entry?.languageCode != current, entry?.languageCode != "en" else { return .complete() }
        return suggestion(system)
    } |> filter { $0.languages.count >= 2 } |> take(1)
}

func askForLanguage(_ context: any AppAccountContext, system: String, suggestion: @escaping (String) -> Signal<LanguageSuggestion, NoError>) -> Disposable {
    let entries = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization())
    return (suggestedLanguage(entries, system: system, current: { appCurrentLanguage.languageCode }, suggestion: suggestion) |> deliverOnMainQueue).start(next: { [weak context] question in
        guard let context else { return }
        LoomScreens.present("settings.language.suggestion", context: context, state: ["data": .record([
            "code": .string(question.code),
            "languages": .list(question.languages.map { .record(["code": .string($0.languageCode), "title": .string($0.title), "localizedTitle": .string($0.localizedTitle)]) }),
            "header": .string(question.header), "englishHeader": .string(NativeLocalization(headerKey)),
            "other": .string(question.other), "englishOther": .string(NativeLocalization(otherKey)),
        ])])
    })
}

public func askForLanguage(_ context: any AppAccountContext) -> Disposable {
    let localization = context.engine.localization
    return askForLanguage(context, system: SystemLanguage.current.code) {
        localization.suggestedLocalizationInfo(languageCode: $0, extractKeys: [headerKey, otherKey]) |> map {
            LanguageSuggestion(code: $0.languageCode, languages: $0.availableLocalizations, header: $0.localizedKey(headerKey), other: $0.localizedKey(otherKey))
        }
    }
}
