import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SettingsRules
import SwiftSignalKit
import TelegramCore

final class ClientSettingsSearch {
    private let evaluator: LoomDocumentEvaluator
    private var routes: [String: [String: Value]] = [:]

    static let document = "settings.search.match"

    init(_ document: Document, libraries: LoomLibraries) {
        evaluator = LoomDocumentEvaluator(id: Self.document, document: document, libraries: libraries, trust: .app)
    }

    func entries(canAddAccount: Bool, proxies: [ProxyServerSettings], languages: Value, opens: ([String: Value]) -> Bool) -> [Value] {
        let facts: Value = ["canAddAccount": .bool(canAddAccount), "proxyKinds": .list(proxies.map { .string(Self.kind($0)) }), "languages": .list(packs(languages))]
        let entries = (evaluator.value("catalog", [facts], slot: "entries")?.asList ?? []).filter { Self.route($0).map(opens) == true }
        routes = entries.reduce(into: [:]) { routes, entry in
            if let id = entry.fields?["id"]?.asString { routes[id] = Self.route(entry) }
        }
        return entries
    }

    func route(_ id: String) -> [String: Value]? { routes[id] }

    private func packs(_ languages: Value) -> [Value] {
        let fields = languages.fields
        let saved = fields?["saved"]?.asList ?? [], official = fields?["official"]?.asList ?? []
        func code(_ pack: Value) -> String? { pack.fields?["code"]?.asString }
        let packs = Dictionary((official + saved).compactMap { pack in code(pack).map { ($0, pack) } }) { first, _ in first }
        let order = evaluator.value("languageOrder", [.list(saved.compactMap(code).map(Value.string)), .list(official.compactMap(code).map(Value.string)), fields?["current"] ?? .null], slot: "languages")
        return order?.asList?.compactMap { $0.asString.flatMap { packs[$0] } } ?? []
    }

    private static func route(_ entry: Value) -> [String: Value]? { entry.fields?["route"]?.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } }

    private static func kind(_ server: ProxyServerSettings) -> String {
        if case .socks5 = server.connection { return "socks5" }
        return ""
    }

    static func words(_ text: String) -> [Value] {
        let characters = Array(text.folding(options: .diacriticInsensitive, locale: nil).lowercased())
        var words: [String] = [], word = ""
        func finish() {
            if !word.isEmpty { words.append(word) }
            word = ""
        }
        for (index, character) in characters.enumerated() {
            if isWritten(character) {
                finish()
                words.append(String(character))
            } else if isPart(character) || (isApostrophe(character) && !word.isEmpty && characters.indices.contains(index + 1) && isPart(characters[index + 1])) {
                word.append(character)
            } else {
                finish()
            }
        }
        finish()
        return words.map { .list($0.utf16.map { .int(Int($0)) }) }
    }

    private static func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private static func isApostrophe(_ character: Character) -> Bool { character == "'" || character == "\u{2019}" }

    private static func isWritten(_ character: Character) -> Bool {
        guard character.isLetter, let scalar = character.unicodeScalars.first else { return false }
        return unspaced.contains { $0.contains(scalar.value) }
    }

    private static let unspaced: [ClosedRange<UInt32>] = [0x0E00 ... 0x0EFF, 0x1000 ... 0x109F, 0x1780 ... 0x17FF, 0x3040 ... 0x30FF, 0x3400 ... 0x9FFF, 0xF900 ... 0xFAFF, 0x20000 ... 0x3FFFF]
}

extension ClientPages {
    func settingsCatalog(_ mode: String) -> Signal<Value, NoError> {
        guard mode != "off", let search else { return .single(.null) }
        let engine = account.engine
        let recent: Signal<[SettingsSearchableItemId]?, NoError> = mode == "recent" ? engine.settingsSearchRecentItems() |> map(Optional.some) : .single(nil)
        return combineLatest(queue: .mainQueue(), canAddAccount, account.languages, proxyServers, recent) |> map { [weak self] canAdd, languages, proxies, recent in
            let entries = search.entries(canAddAccount: canAdd, proxies: proxies, languages: languages) { self?.opens($0) == true }
            return ["items": .list(entries), "faq": [], "recentIds": recent.map { .list($0.map { .string(String($0.index)) }) } ?? .null]
        }
    }

    func searchLostFocus(_ isSearching: Bool, _ query: String) {
        guard let settings = app.screens["settings"] else { return }
        if isSearching {
            if query.isEmpty { settings.show(["searching": false]) }
        } else if !query.isEmpty || settings.input("search").map({ settings.pressedAt.y > Self.bottom($0) }) == true {
            settings.show(["searching": true])
        }
    }

    private static func bottom(_ element: Element) -> CGFloat {
        sequence(first: element) { $0.parent }.reduce(element.frame.height) { $0 + $1.frame.minY }
    }

    func openSetting(_ id: String, _ call: LoomCall) {
        guard let route = search?.route(id), let item = Int64(id).flatMap(SettingsSearchableItemId.init(index:)) else { return call.reply() }
        account.engine.addRecentSettingsSearchItem(item)
        let screen = route["screen"]?.asString ?? "", focus: [String: Value] = route["focus"].map { ["focus": $0] } ?? [:]
        switch route["kind"]?.asString {
        case "support": return call.reply("ask")
        case "language":
            let _ = account.applyLanguage(route["code"]?.asString ?? "").start(error: { _ in call.reply() }, completed: { call.reply() })
            return
        case "screen":
            clear()
            isEditor(screen) ? openEditor(screen, focus) : open(screen, focus)
        case "account":
            clear()
            openEditor("settings.editAccountInfo", focus)
        case "category":
            clear()
            let category = route["category"] ?? .null
            open("settings.notificationcategory", focus.merging(["category": category, "stories": .bool(category == "stories")]) { $1 })
        case "selective":
            clear()
            account.openPrivacy(route["rule"]?.asString ?? "")
        case "twoStep":
            clear()
            account.openPrivacy("twoStep")
        case "modal": screen == "settings.phone.intro" ? changeNumber() : show(screen)
        case "addAccount": section("addAccount")
        case "proxy": section("proxy")
        case "faq": help("faq")
        default: break
        }
        call.reply()
    }

    private func opens(_ route: [String: Value]) -> Bool {
        let screen = route["screen"]?.asString ?? ""
        switch route["kind"]?.asString {
        case "screen": return isPage(screen) || isEditor(screen)
        case "modal": return isSheet(screen) || screen == "settings.phone.intro"
        case "selective": return SelectivePrivacySettingsKind(rawValue: route["rule"]?.asString ?? "") != nil
        case "account", "addAccount", "category", "faq", "language", "proxy", "support", "twoStep": return true
        default: return false
        }
    }
}
