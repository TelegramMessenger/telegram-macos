import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPreferences {
    struct Stored: Codable, Equatable {
        var powerSaving = false
        var lowBattery = 10
        var liquidGlass = false
        var powerKeys: [String] = []
        var translateChats = false
        var rightToLeftInterface = true
        var ignoredCodes: [String] = []
        var suggestsEmoji: Bool?
    }

    struct Pack: Equatable {
        let code: String
        let title: String
        let localized: String
    }

    struct AppliedLanguage: Equatable {
        let code: String
        let base: String
        let pluralization: String
        let localizedName: String?
    }

    static let liteKeys = ["video", "gif", "stickers", "emoji", "emoji_effects", "animations", "blur", "menu_animations"]

    static let sampleOfficial: [Pack] = [
        Pack(code: "en", title: "English", localized: "English"),
        Pack(code: "de", title: "German", localized: "Deutsch"),
        Pack(code: "es", title: "Spanish", localized: "Español"),
        Pack(code: "fr", title: "French", localized: "Français"),
        Pack(code: "ru", title: "Russian", localized: "Русский"),
        Pack(code: "ar", title: "Arabic", localized: "العربية"),
    ]

    static let sampleSaved: [Pack] = [
        Pack(code: "en-sample", title: "Sample Pack", localized: "Sample Pack"),
    ]

    private let account: Account
    private let engine: TelegramEngine
    private let manager: AccountManager<TelegramAccountManagerTypes>?
    private let sample: Bool
    private let storageURL: URL
    private let stored: ValuePromise<Stored>
    private let sampleLanguage: ValuePromise<String>
    private let savedSample: ValuePromise<[Pack]>
    private var current: Stored
    private var currentSampleLanguage = "en"
    private var sampleSavedPacks: [Pack]

    init(account: Account, engine: TelegramEngine, manager: AccountManager<TelegramAccountManagerTypes>?, sample: Bool, storageURL: URL? = nil) {
        self.account = account
        self.engine = engine
        self.manager = manager
        self.sample = sample
        let url = storageURL ?? URL(fileURLWithPath: account.basePath).appendingPathComponent("client-preferences.json")
        self.storageURL = url
        let loaded = Self.load(from: url)
        self.current = loaded
        self.stored = ValuePromise(loaded, ignoreRepeated: true)
        self.sampleLanguage = ValuePromise("en", ignoreRepeated: true)
        self.sampleSavedPacks = Self.sampleSaved
        self.savedSample = ValuePromise(Self.sampleSaved, ignoreRepeated: false)
    }

    var snapshot: Stored { current }
    var suggestsEmoji: Signal<Bool, NoError> { stored.get() |> map { $0.suggestsEmoji ?? true } |> distinctUntilChanged }

    private var appliedLanguage: Signal<AppliedLanguage, NoError> {
        let fallbackCode = ClientLanguage.system.code
        let fallback = AppliedLanguage(code: fallbackCode, base: fallbackCode, pluralization: fallbackCode, localizedName: nil)
        guard let manager else { return .single(fallback) }
        return manager.sharedData(keys: [SharedDataKeys.localizationSettings]) |> map { view in
            guard let settings = view.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self) else {
                return fallback
            }
            let primary = settings.primaryComponent
            let active = settings.secondaryComponent ?? primary
            return AppliedLanguage(
                code: active.languageCode,
                base: primary.languageCode,
                pluralization: active.customPluralizationCode ?? primary.customPluralizationCode ?? active.languageCode,
                localizedName: active.localizedName.isEmpty ? nil : active.localizedName
            )
        } |> distinctUntilChanged
    }

    var languageName: Signal<String, NoError> {
        if sample {
            return combineLatest(sampleLanguage.get(), savedSample.get()) |> map { code, saved in
                (Self.sampleOfficial + saved).first { $0.code == code }?.localized ?? code
            }
        }
        let list = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList())
        return combineLatest(appliedLanguage, list) |> map { applied, list in
            if let name = applied.localizedName { return name }
            let all = list.availableOfficialLocalizations + list.availableSavedLocalizations
            return all.first { $0.languageCode == applied.code }?.localizedTitle ?? ""
        }
    }

    func setting(_ key: String) -> LoomAppSetting? {
        switch key {
        case "emoji.suggest":
            return makeSetting(key, .bool, read: { .bool($0.suggestsEmoji ?? true) }) { state, value in
                if case let .bool(on) = value { state.suggestsEmoji = on }
            }
        case "power.saving":
            return makeSetting(key, .bool, read: { .bool($0.powerSaving) }) { state, value in
                if case let .bool(on) = value { state.powerSaving = on }
            }
        case "power.low_battery":
            return makeSetting(key, .int(10 ... 100, step: 10), read: { .int($0.lowBattery) }) { state, value in
                if let level = value.asInt { state.lowBattery = max(10, min(100, (level / 10) * 10)) }
            }
        case "power.liquid_glass":
            return makeSetting(key, .bool, read: { .bool($0.liquidGlass) }) { state, value in
                if case let .bool(on) = value { state.liquidGlass = on }
            }
        case "power.keys":
            return makeSetting(key, .subset(Self.liteKeys), read: { .list($0.powerKeys.map(Value.string)) }) { state, value in
                if let list = value.asList {
                    let allowed = Set(Self.liteKeys)
                    state.powerKeys = list.compactMap(\.asString).filter { allowed.contains($0) }
                }
            }
        default:
            return nil
        }
    }

    func languages() -> Signal<Value, NoError> {
        let catalog = Translate.codes.map { LoomAppData.translationLanguage(language: $0.language, codes: $0.code, localizationKey: $0.localizationKey) }
        if sample {
            let base = ClientLanguage.system.code
            return combineLatest(stored.get(), sampleLanguage.get(), savedSample.get()) |> map { state, code, saved in
                let official = Self.sampleOfficial.map { LoomAppData.languagePack(code: $0.code, title: $0.title, localized: $0.localized) }
                let savedValues = saved.map { LoomAppData.languagePack(code: $0.code, title: $0.title, localized: $0.localized) }
                return LoomAppData.languagesList(
                    current: code,
                    baseLanguage: base,
                    saved: savedValues,
                    official: official,
                    translateChats: state.translateChats,
                    premium: false,
                    rightToLeftLanguage: Self.isRightToLeft([code]),
                    rightToLeftInterface: state.rightToLeftInterface,
                    ignoredCodes: state.ignoredCodes.sorted(),
                    translationLanguages: catalog
                )
            }
        }
        let list = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList())
        let me = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        return combineLatest(stored.get(), appliedLanguage, list, me) |> map { state, applied, list, peer in
            let official = list.availableOfficialLocalizations.map { LoomAppData.languagePack(code: $0.languageCode, title: $0.title, localized: $0.localizedTitle) }
            let saved = list.availableSavedLocalizations.map { LoomAppData.languagePack(code: $0.languageCode, title: $0.title, localized: $0.localizedTitle) }
            return LoomAppData.languagesList(
                current: applied.code,
                baseLanguage: applied.base,
                saved: saved,
                official: official,
                translateChats: state.translateChats,
                premium: peer?.isPremium ?? false,
                rightToLeftLanguage: Self.isRightToLeft([applied.code, applied.base, applied.pluralization]),
                rightToLeftInterface: state.rightToLeftInterface,
                ignoredCodes: state.ignoredCodes.sorted(),
                translationLanguages: catalog
            )
        }
    }

    func applyLanguage(_ code: String) -> Signal<Void, String> {
        if sample {
            currentSampleLanguage = code
            sampleLanguage.set(code)
            return .complete()
        }
        guard let manager else { return .fail("unsupported") }
        return engine.localization.downloadAndApplyLocalization(accountManager: manager, languageCode: code)
            |> mapError { _ in "failed" }
            |> deliverOnMainQueue
    }

    func removeLanguage(_ code: String) {
        if sample {
            sampleSavedPacks.removeAll { $0.code == code }
            savedSample.set(sampleSavedPacks)
            if currentSampleLanguage == code {
                currentSampleLanguage = "en"
                sampleLanguage.set("en")
            }
            return
        }
        let _ = engine.localization.removeSavedLocalization(languageCode: code).start()
    }

    func toggleTranslation() {
        update { $0.translateChats.toggle() }
    }

    func toggleRTL() {
        update { $0.rightToLeftInterface.toggle() }
    }

    func toggleIgnoredLanguage(_ code: String) {
        update { state in
            if let index = state.ignoredCodes.firstIndex(of: code) {
                state.ignoredCodes.remove(at: index)
            } else {
                state.ignoredCodes.append(code)
            }
        }
    }

    static func isRightToLeft(_ codes: [String]) -> Bool {
        for code in codes where !code.isEmpty {
            let base = code.split(separator: "-").first.map(String.init) ?? code
            if Locale.characterDirection(forLanguage: code) == .rightToLeft || Locale.characterDirection(forLanguage: base) == .rightToLeft {
                return true
            }
        }
        return false
    }

    private func makeSetting(_ key: String, _ kind: LoomAppSetting.Kind, read: @escaping (Stored) -> Value, apply: @escaping (inout Stored, Value) -> Void) -> LoomAppSetting {
        LoomAppSetting(key, kind, observe: { [weak self] emit in
            guard let self else { return {} }
            let disposable = (self.stored.get() |> map(read) |> distinctUntilChanged |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }, write: { [weak self] value in
            self?.update { apply(&$0, value) }
        })
    }

    private func update(_ mutate: (inout Stored) -> Void) {
        var next = current
        mutate(&next)
        guard next != current else { return }
        current = next
        stored.set(next)
        Self.save(next, to: storageURL)
    }

    static func load(from url: URL) -> Stored {
        guard let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(Stored.self, from: data) else {
            return Stored()
        }
        return decoded
    }

    static func save(_ state: Stored, to url: URL) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
