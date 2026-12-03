import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramUtils
import AlertsUI
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

struct LanguageSuggestion {
    let languageCode: String
    let localizations: [LocalizationInfo]
    let localized: (String) -> String

    init(_ info: SuggestedLocalizationInfo) {
        self.init(languageCode: info.languageCode, localizations: info.availableLocalizations, localized: info.localizedKey)
    }

    init(languageCode: String, localizations: [LocalizationInfo], localized: @escaping (String) -> String) {
        self.languageCode = languageCode
        self.localizations = localizations
        self.localized = localized
    }
}

enum SuggestionLocalizationLoomLibrary {
    static func layout(title suggestedTitle: String) -> Value {
        let font = NSFont.normal(.title)
        let title = NSAttributedString(string: suggestedTitle, attributes: [.font: font])
        let titleHeight = TextSystem.shapeAttributedText(title, maxWidth: 240, alignment: .natural)?.size.height ?? 0
        return .record([
            "titleTop": .double(24 - titleHeight),
            "rowTitleHeight": .double(TextSystem.singleLineHeight(for: font)),
            "separatorHeight": .double(Double(CGFloat.borderSize)),
        ])
    }

    static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        base.derived {
            var context = base.refreshTheme()
            context.theme.nativeFonts["suggestionTitle"] = NSFont.normal(.title)
            context.theme.nativeFonts["suggestionSubtitle"] = NSFont.normal(.text)
            context.theme.colors["suggestionBorder"] = presentation.colors.border.cgColor
            context.theme.colors["suggestionPressed"] = NSColor.grayTransparent.cgColor
            return context
        }
    }

    static func make(context: any AccountContextProtocol, suggestion: LanguageSuggestion) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("suggestLanguage.state") { _, _, update in
            update(record(suggestion))
            return {}
        }
        libraries.implementAction("suggestLanguage.apply") { args, _ in
            guard let code = args.first?.asString else { return }
            let engine = context.engine.localization
            _ = engine.markSuggestedLocalizationAsSeenInteractively(languageCode: suggestion.languageCode).start()
            _ = showModalProgress(signal: engine.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: code), for: context.window).start()
        }
        libraries.implementAction("suggestLanguage.other") { _, _ in
            LoomScreens.open("settings.language", context: context, presentation: .push)
            _ = context.engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: suggestion.languageCode).start()
        }
        return libraries
    }

    static func record(_ suggestion: LanguageSuggestion) -> Value {
        let english = suggestion.localizations.last { $0.languageCode == "en" }
        let current = suggestion.localizations.last { $0.languageCode == suggestion.languageCode }
        let swap = ["nl", "es", "it", "de", "pt"].contains(suggestion.languageCode)
        func row(_ id: String, _ info: LocalizationInfo) -> Value {
            .record(["id": .string(id), "code": .string(info.languageCode), "title": .string(info.localizedTitle), "subtitle": .string(info.title)])
        }
        let rows = [english.map { row("en", $0) }, current.map { row("current", $0) }].compactMap { $0 }
        let initial = swap ? current?.languageCode : english?.languageCode
        return .record([
            "ready": .bool(true),
            "title": .string(suggestion.localized("Suggest.Localization.Header")),
            "subtitle": .string(NativeLocalization("Suggest.Localization.Header")),
            "rows": .list(swap ? Array(rows.reversed()) : rows),
            "initial": .string(initial ?? "en"),
            "other": .record(["id": .string("other"), "code": .string(""), "title": .string(suggestion.localized("Suggest.Localization.Other")), "subtitle": .string(NativeLocalization("Suggest.Localization.Other"))]),
        ])
    }
}
