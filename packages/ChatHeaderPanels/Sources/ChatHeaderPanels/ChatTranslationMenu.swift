import FeatureNavigation
import LoomUI
import ChatCore
import ChatHistoryModel
import TelegramCore
import OnDeviceSpeech
import Localization
import TelegramTheme
import InputDataUI
import LoomCore

public func chatTranslationMenuItem(chatInteraction: ChatInteraction) -> ContextMenuItem? {
    guard let translate = chatInteraction.presentation.translateState else { return nil }
    return translationItems(chatInteraction, translate, header: true).first
}

func chatTranslationSettingsMenu(chatInteraction: ChatInteraction, translate: ChatPresentationInterfaceState.TranslateState) -> LoomMenuHost {
    LoomMenuHost.menu(translationItems(chatInteraction, translate, header: false), betterInside: true)
}

private func translationItems(_ interaction: ChatInteraction, _ translate: ChatPresentationInterfaceState.TranslateState, header: Bool) -> [ContextMenuItem] {
    let languages: [Value] = Translate.codes.map { (name: _NSLocalizedString($0.localizationKey), codes: $0.code) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        .map { .record(["name": .string($0.name), "codes": .list($0.codes.map(Value.string))]) }
    let data: Value = .record([
        "header": .bool(header), "allowed": .bool(translate.canTranslate),
        "restricted": .bool(interaction.presentation.peer?.restrictionText(interaction.presentation.contentSettings) != nil),
        "active": .bool(translate.translate), "paywall": .bool(translate.paywall),
        "source": translate.from.flatMap { Translate.find($0) }.map { .string(_NSLocalizedString($0.localizationKey)) } ?? .null,
        "target": Translate.find(translate.to).map { .string(_NSLocalizedString($0.localizationKey)) } ?? .null,
        "to": .string(translate.to), "tone": .string(translate.tone.rawValue),
        "local": .string(Translate.normalizeLanguageCode(appAppearance.languageCode)), "languages": .list(languages)
    ])
    return LoomMenuHost.items("chat.translation.menu", bundle: ChatCoreBundle.bundle, data: data) { [weak interaction, from = translate.from] id in
        guard let interaction else { return }
        if let args = id.asList, args.count == 2, let value = args[1].asString {
            if args[0].text == "language" { interaction.translateTo(value) }
            if args[0].text == "tone", let tone = TranslationTone(rawValue: value) { interaction.setTranslateTone(tone) }
            return
        }
        switch id.text {
        case "toggle": interaction.toggleTranslate()
        case "hide": interaction.hideTranslation()
        case "ignore": if let from { interaction.doNotTranslate(from) }
        case "about": interaction.interactionContext.openFeaturePage("cocoon")
        default: break
        }
    }
}
