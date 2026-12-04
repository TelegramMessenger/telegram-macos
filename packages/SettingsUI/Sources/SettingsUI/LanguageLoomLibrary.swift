import FoundationUtils
import InAppSettings
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum LanguageLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.language])
        let accountManager = context.sharedContext.accountManager
        let download = LanguagePackDownload()

        libraries.implementSource("language.list") { _, _, update in
            let list = context.account.postbox.preferencesView(keys: [PreferencesKeys.localizationListState]) |> map { view in
                view.values[PreferencesKeys.localizationListState]?.get(LocalizationListState.self) ?? .defaultSettings
            }
            let peer = getPeerView(peerId: context.peerId, postbox: context.account.postbox)
            let signal = combineLatest(list, baseAppSettings(accountManager: accountManager), appearanceSignal, peer, download.code.get())
            let disposable = (signal |> deliverOnMainQueue).start(next: { list, settings, appearance, peer, loading in
                update(record(list: list, settings: settings, language: appearance.language, isPremium: peer?.isPremium ?? context.isPremium, loading: loading))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("language.change") { args, _ in
            let code = args[0].text
            guard code != appCurrentLanguage.primaryLanguage.languageCode else { return }
            download.apply(code, using: context.engine.localization.downloadAndApplyLocalization(accountManager: accountManager, languageCode: code))
        }
        libraries.implementAction("language.remove") { args, _ in
            _ = context.engine.localization.removeSavedLocalization(languageCode: args[0].text).start()
        }
        libraries.implementAction("language.toggleTranslateChats") { _, _ in
            _ = updateBaseAppSettingsInteractively(accountManager: accountManager, { settings in
                settings.withUpdatedTranslateChannels(!settings.translateChats)
            }).start()
        }
        libraries.implementAction("language.doNotTranslate") { args, _ in
            let code = args[0].text
            _ = updateBaseAppSettingsInteractively(accountManager: accountManager, { settings in
                var ignored = settings.doNotTranslate
                if !ignored.insert(code).inserted {
                    ignored.remove(code)
                }
                return settings.withUpdatedDoNotTranslate(ignored)
            }).start()
        }
        return libraries
    }

    static func record(list: LocalizationListState, settings: BaseApplicationSettings, language: TelegramLocalization, isPremium: Bool, loading: String) -> Value {
        var ignored = settings.doNotTranslate.compactMap { SettingsHooks.shared.translateFindLanguage($0) }.sorted { $0.language < $1.language }
        if ignored.isEmpty, let base = SettingsHooks.shared.translateFindLanguage(language.baseLanguageCode) {
            ignored.append(base)
        }
        let ignoredNames = Set(ignored.map(\.language))
        let ignoreTitle = ignored.map { _NSLocalizedString($0.localizationKey) }.joined(separator: ", ")
        let alphabetical = SettingsHooks.shared.translateLanguages().sorted { $0.language < $1.language }
        var codes = alphabetical.filter { ignoredNames.contains($0.language) } + alphabetical.filter { !ignoredNames.contains($0.language) }
        if let index = codes.firstIndex(where: { $0.code.contains(language.baseLanguageCode) }) {
            codes.move(at: index, to: 0)
        }
        let menu: [Value] = codes.compactMap { code in
            guard let id = code.code.first else { return nil }
            return .record(["id": .string(id), "title": .string(code.language), "checked": .bool(ignoredNames.contains(code.language))])
        }

        func packs(_ list: [LocalizationInfo], excluding: Set<String> = []) -> [Value] {
            var seen = excluding
            return list.compactMap { pack in
                guard seen.insert(pack.languageCode).inserted else { return nil }
                return .record(["code": .string(pack.languageCode), "title": .string(pack.title), "localized": .string(pack.localizedTitle)])
            }
        }
        let official = list.availableOfficialLocalizations
        return .record([
            "ready": .bool(!list.availableSavedLocalizations.isEmpty || !official.isEmpty),
            "current": .string(language.primaryLanguage.languageCode),
            "loading": .string(loading),
            "saved": .list(packs(list.availableSavedLocalizations, excluding: Set(official.map(\.languageCode)))),
            "official": .list(packs(official)),
            "translateChats": .bool(settings.translateChats),
            "premium": .bool(isPremium),
            "ignoreTitle": .string(ignoreTitle),
            "codes": .list(menu)
        ])
    }
}

private final class LanguagePackDownload {
    let code = ValuePromise("", ignoreRepeated: true)
    private let disposable = MetaDisposable()

    func apply(_ languageCode: String, using signal: Signal<Void, DownloadAndApplyLocalizationError>) {
        disposable.set(nil)
        code.set(languageCode)
        disposable.set((signal |> deliverOnMainQueue).start(error: { [code] _ in
            code.set("")
        }, completed: { [code] in
            code.set("")
        }))
    }

    deinit {
        disposable.dispose()
    }
}
