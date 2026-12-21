import Foundation
import LoomAppKit; import TelegramTheme
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI

struct SettingsSearchableItem<Context: AccountContextProtocol> {
    let id: SettingsSearchableItemId
    let value: Value
    let open: (Context, LoomNavigationHost?, @escaping (LoomScreenHost) -> Void) -> Void
    var load: ((Context) -> Signal<Value, NoError>)? = nil
}

private enum SettingsSearchDocument {
    static let document = SettingsLogicDocument("settings.search.match")

    static func run(_ event: String, _ args: [Value], result: String) -> [Value] {
        let libraries = LoomLibraries([LoomTelegramLibraries.library("app")])
        LoomAppData.installTokenizer(libraries, settingsSearchWordTokens)
        return document.run(event, args, libraries: libraries, result: result).asList ?? []
    }
}

public func settingsSearchWordTokens(_ string: String) -> [Value] {
    let text = string.folding(options: .diacriticInsensitive, locale: .current).lowercased() as NSString
    let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, text, CFRangeMake(0, text.length), UInt(kCFStringTokenizerUnitWord), CFLocaleCopyCurrent())
    var tokens: [Value] = []
    while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
        let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        guard range.location >= 0, range.length != 0 else { continue }
        let word = text.substring(with: NSRange(location: range.location, length: range.length))
        tokens.append(.list(word.utf16.map { .int(Int($0)) }))
    }
    return tokens
}

func settingsSearchDisplayTexts<Context: AccountContextProtocol>(_ items: [SettingsSearchableItem<Context>]) -> [(title: String, breadcrumbs: [String])] {
    SettingsSearchDocument.run("display", [.list(items.map(\.value))], result: "displayed").map { value in
        guard case let .record(fields) = value else { return ("", []) }
        return (fields["title"]?.text ?? "", fields["breadcrumbs"]?.asList?.map(\.text) ?? [])
    }
}

func searchSettingsItems<Context: AccountContextProtocol>(items: [SettingsSearchableItem<Context>], query: String) -> [SettingsSearchableItem<Context>] {
    SettingsSearchDocument.run("search", [.list(items.map(\.value)), .string(query)], result: "matched").compactMap {
        guard let index = $0.asInt, items.indices.contains(index) else { return nil }
        return items[index]
    }
}

func settingsSearchLocalizations(saved: [LocalizationInfo], official: [LocalizationInfo], activeLanguageCode: String?) -> [LocalizationInfo] {
    let choices = SettingsSearchDocument.run("languageOrder", [
        .list(saved.map { .string($0.languageCode) }),
        .list(official.map { .string($0.languageCode) }),
        activeLanguageCode.map(Value.string) ?? .null,
    ], result: "languages")
    let byCode = Dictionary((official + saved).map { ($0.languageCode, $0) }, uniquingKeysWith: { first, _ in first })
    return choices.compactMap { $0.asString.flatMap { byCode[$0] } }
}

func settingsSearchQuestions<Context: AccountContextProtocol>(_ questions: [Value], open: @escaping (Context, Int) -> Void) -> [SettingsSearchableItem<Context>] {
    settingsSearchItems("questions", .list(questions)) { route in
        guard let index = route["index"]?.asInt else { return nil }
        return { context, _, _ in open(context, index) }
    }
}

private typealias SettingsSearchOpen<Context: AccountContextProtocol> = (Context, LoomNavigationHost?, @escaping (LoomScreenHost) -> Void) -> Void

private func settingsSearchItems<Context: AccountContextProtocol>(_ event: String, _ facts: Value, open: (LoomRecord) -> SettingsSearchOpen<Context>?) -> [SettingsSearchableItem<Context>] {
    SettingsSearchDocument.run(event, [facts], result: "entries").compactMap { value in
        guard case let .record(fields) = value, case let .record(route)? = fields["route"],
              let id = fields["id"]?.asString.flatMap(Int64.init).flatMap(SettingsSearchableItemId.init(index:)) else { return nil }
        return SettingsSearchableItem(id: id, value: value, open: open(route) ?? { _, _, _ in }, load: settingsSearchLoad(route))
    }
}

private func settingsSearchLoad<Context: AccountContextProtocol>(_ route: LoomRecord) -> ((Context) -> Signal<Value, NoError>)? {
    switch route["kind"]?.asString {
    case "support":
        return { _ in .single(.string("ask")) }
    case "language":
        guard let code = route["code"]?.asString else { return nil }
        return { context in
            context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: code)
                |> map { _ in Value.null }
                |> `catch` { _ in Signal<Value, NoError>.complete() }
        }
    default:
        return nil
    }
}

private func settingsSearchOpen<Context: AccountContextProtocol>(_ route: LoomRecord, privacySettings: AccountPrivacySettings?) -> SettingsSearchOpen<Context>? {
    let screen = route["screen"]?.asString ?? ""
    let focus = route["focus"]?.asString
    switch route["kind"]?.asString {
    case "screen":
        return { context, _, present in
            (LoomScreens.controller(screen, context: context, state: focus.map { ["focus": .string($0)] } ?? [:]) as? LoomScreenHost).map(present)
        }
    case "account":
        return { context, _, present in
            (LoomScreens.controller("settings.editAccountInfo", context: context, state: ["focus": .string(focus ?? "")]) as? LoomScreenHost).map(present)
        }
    case "addAccount":
        return { context, _, _ in
            context.sharedContext.beginNewAuth(testingEnvironment: Platform.current.input.currentEvent?.modifiers.contains(.command) == true)
        }
    case "modal":
        return { context, _, _ in LoomScreens.open(screen, context: context, presentation: .modal) }
    case "category":
        guard let category = route["category"]?.asString, ["privateChats", "groupChats", "channels", "stories"].contains(category) else { return nil }
        return { context, _, present in
            (LoomScreens.controller("settings.notificationcategory", context: context, state: ["category": .string(category), "stories": .bool(category == "stories"), "focus": .string(focus ?? "")]) as? LoomScreenHost).map(present)
        }
    case "selective":
        guard let kind = route["rule"]?.asString.flatMap(SelectivePrivacySettingsKind.init(rawValue:)) else { return nil }
        return { context, _, present in
            let signal = privacySettings.map(Signal<AccountPrivacySettings, NoError>.single) ?? context.engine.privacy.requestAccountPrivacySettings()
            _ = (signal |> deliverOnMainQueue).start(next: { info in
                (LoomScreens.controller("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(shortcut: kind, settings: info)]) as? LoomScreenHost).map(present)
            })
        }
    case "twoStep":
        return { context, navigation, present in
            (LoomScreens.controller("settings.twostep", context: context, native: ["presentController": settingsTwoStepPresenter { navigation }]) as? LoomScreenHost).map(present)
        }
    case "proxy":
        return { context, _, present in
            (LoomScreens.controller("proxy.list", context: context, native: ["pushController": present]) as? LoomScreenHost).map(present)
        }
    case "chatBackground":
        return { context, _, _ in
            if let modal = LoomScreens.modal("wallpaper.picker", context: context) { LoomScreens.present(modal, for: context.window) }
        }
    case "faq":
        return { context, _, _ in
            _ = (cachedFaqInstantPage(context: context) |> deliverOnMainQueue).start(next: { SettingsHooks.shared.executeInAppLink($0) })
        }
    default:
        return nil
    }
}

func settingsSearchableItems<Context: AccountContextProtocol>(context: Context, privacySettings: Signal<AccountPrivacySettings?, NoError>) -> Signal<[SettingsSearchableItem<Context>], NoError> {
    let canAddAccount = otherActiveAccountCount(context: context) |> take(1) |> map { $0 + 1 < maximumNumberOfAccounts }
    let proxyServers = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> map { ($0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings).servers }
    let localizationList = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList())
    let localizations = combineLatest(localizationList, context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.localizationSettings]))
        |> map { list, sharedData -> [LocalizationInfo] in
            let active = sharedData.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self)?.primaryComponent.languageCode
            return settingsSearchLocalizations(saved: list.availableSavedLocalizations, official: list.availableOfficialLocalizations, activeLanguageCode: active)
        }
    return combineLatest(canAddAccount, localizations, proxyServers, privacySettings |> take(1))
        |> map { canAddAccount, localizations, proxyServers, privacySettings in
            let facts = Value.record([
                "canAddAccount": .bool(canAddAccount),
                "proxyKinds": .list(proxyServers.map { .string($0.loomKind) }),
                "languages": .list(localizations.map { .record(["code": .string($0.languageCode), "title": .string($0.title), "localized": .string($0.localizedTitle)]) }),
            ])
            return settingsSearchItems("catalog", facts) { settingsSearchOpen($0, privacySettings: privacySettings) }
        }
}
