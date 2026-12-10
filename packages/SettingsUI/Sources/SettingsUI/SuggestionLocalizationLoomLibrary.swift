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
            "titleHeight": .double(titleHeight),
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
        let languages: [Value] = suggestion.localizations.map { info in
            .record(["code": .string(info.languageCode), "title": .string(info.title), "localizedTitle": .string(info.localizedTitle)])
        }
        return .record([
            "code": .string(suggestion.languageCode),
            "languages": .list(languages),
            "header": .string(suggestion.localized("Suggest.Localization.Header")),
            "englishHeader": .string(NativeLocalization("Suggest.Localization.Header")),
            "other": .string(suggestion.localized("Suggest.Localization.Other")),
            "englishOther": .string(NativeLocalization("Suggest.Localization.Other")),
        ])
    }
}
