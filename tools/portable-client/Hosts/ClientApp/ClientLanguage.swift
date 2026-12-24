import Foundation
import InAppSettings
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

extension SystemLanguage {
    var documents: Locale { Locale(identifier: formatsIdentifier + "-u-hc-h23") }

    static func applied(_ manager: AccountManager<TelegramAccountManagerTypes>?) -> Signal<LocalizationComponent?, NoError> { settings(manager) |> map { $0.map { $0.secondaryComponent ?? $0.primaryComponent } } }

    static func catalog(_ manager: AccountManager<TelegramAccountManagerTypes>?) -> Signal<LoomLanguageCatalog, NoError> {
        settings(manager) |> map { settings in
            let base = settings?.primaryComponent.languageCode ?? current.code, active = settings.map { $0.secondaryComponent ?? $0.primaryComponent }, code = active?.languageCode ?? base
            let plural = active?.customPluralizationCode ?? settings?.primaryComponent.customPluralizationCode ?? code
            return LoomLanguageCatalog(current: code, base: base, rtl: FastSettings.isRightToLeftLanguage([code, base, plural]), translations: Translate.codes.map { ($0.language, $0.code, $0.localizationKey) })
        }
    }

    private static func settings(_ manager: AccountManager<TelegramAccountManagerTypes>?) -> Signal<LocalizationSettings?, NoError> {
        manager.map { $0.sharedData(keys: [SharedDataKeys.localizationSettings]) |> map { $0.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self) } } ?? .single(nil)
    }
}

extension Environment {
    private static let locale = SystemLanguage.current.documents
    var loomLocale: Locale { Self.locale }
}
