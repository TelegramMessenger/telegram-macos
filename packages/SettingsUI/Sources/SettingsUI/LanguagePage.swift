import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TranslationLanguages

final class LanguagePage: LoomAppDataHost, LoomBoundLibrary {
    private static let translations = Translate.codes.map { LoomAppData.translationLanguage(language: $0.language, codes: $0.code, localizationKey: $0.localizationKey) }
    private let context: any AccountContextProtocol

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("language") { self } }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let account = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList(), TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
        let settings = baseAppSettings(accountManager: context.sharedContext.accountManager)
        return combineLatest(queue: .mainQueue(), account, settings, languageSignal, FastSettings.rightToLeftInterfaceEnabledSignal).start(next: { account, settings, language, rightToLeft in
            let current = language.primaryLanguage.languageCode, base = language.baseLanguageCode
            let packs: ([LocalizationInfo]) -> [Value] = { $0.map { LoomAppData.languagePack(code: $0.languageCode, title: $0.title, localized: $0.localizedTitle) } }
            update(LoomAppData.languagesList(
                current: current, baseLanguage: base, saved: packs(account.0.availableSavedLocalizations), official: packs(account.0.availableOfficialLocalizations),
                translateChats: settings.translateChats, premium: account.1?.isPremium ?? false,
                rightToLeftLanguage: FastSettings.isRightToLeftLanguage([current, base, language.pluralizationCode]), rightToLeftInterface: rightToLeft,
                ignoredCodes: settings.doNotTranslate.sorted(), translationLanguages: Self.translations))
        }).dispose
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        let localization = context.engine.localization
        switch request.fields {
        case let .removeLanguage(code): _ = localization.removeSavedLocalization(languageCode: code).start()
        case let .dismissLanguageSuggestion(code): _ = localization.markSuggestedLocalizationAsSeenInteractively(languageCode: code).start()
        case .toggleRTL: FastSettings.rightToLeftInterfaceEnabled.toggle()
        case .toggleTranslation: change { $0.withUpdatedTranslateChannels(!$0.translateChats) }
        case let .toggleIgnoredLanguage(code): change { $0.withUpdatedDoNotTranslate($0.doNotTranslate.symmetricDifference([code])) }
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case let .applyLanguage(code) = request.fields else { return call.fail("unsupported") }
        call.complete(context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: code))
    }

    private func change(_ f: @escaping (BaseApplicationSettings) -> BaseApplicationSettings) {
        _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager, f).start()
    }
}
