import CLoomHost
import ClientSession
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

enum ClientPhone {
    static var countries: [Country] = [] {
        didSet {
            codes = Dictionary(countries.flatMap { country in
                country.countryCodes.flatMap { code in (code.prefixes.isEmpty ? [""] : code.prefixes).map { (code.code + $0, code) } }
            }, uniquingKeysWith: { $1 })
        }
    }

    private static var codes: [String: Country.CountryCode] = [:]

    static func format(_ number: String) -> String {
        let digits = number.filter { $0.isASCII && $0.isNumber }
        guard let code = (1 ... max(1, digits.count)).reversed().lazy.compactMap({ codes[String(digits.prefix($0))] }).first else { return digits.isEmpty ? number : "+" + digits }
        var rest = digits.dropFirst(code.code.count)
        guard let pattern = code.patterns.first(where: { $0.first == rest.first }) ?? code.patterns.last else { return "+\(code.code) \(rest)" }
        var text = ""
        for slot in pattern where !rest.isEmpty {
            text.append(slot == " " ? slot : rest.removeFirst())
        }
        return "+\(code.code) \(text)\(rest)"
    }

    static func values(_ countries: [Country], anonymous: String) -> Value {
        self.countries = countries
        let locale = SystemLanguage.current.locale
        return .list(countries.map { country in
            let name = isTest(country) ? country.name : country.id == "FT" ? anonymous : locale.localizedString(forRegionCode: country.id) ?? country.name
            return ["id": .string(country.id), "name": .string(name), "sortName": .string(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)), "englishName": .string(country.name),
                    "hidden": .bool(country.hidden), "flag": .string(flag(country)), "codes": codes(country)]
        })
    }

    static var list: Value {
        .list(countries.map { country in
            ["id": .string(country.id), "name": .string(country.name), "localizedName": country.localizedName.map(Value.string) ?? .null, "hidden": .bool(country.hidden),
             "flag": .string(country.hidden ? "" : flag(country)), "countryCodes": codes(country)]
        })
    }

    private static func isTest(_ country: Country) -> Bool { country.countryCodes.first?.code == "999" }

    private static func flag(_ country: Country) -> String {
        guard country.id.count == 2, country.id != "FT", !isTest(country) else { return "" }
        return String(String.UnicodeScalarView(country.id.uppercased().unicodeScalars.compactMap { UnicodeScalar(0x1f1a5 + $0.value) }))
    }

    private static func codes(_ country: Country) -> Value {
        .list(country.countryCodes.map { ["code": .string($0.code), "patterns": .list($0.patterns.map(Value.string)), "prefixes": .list($0.prefixes.map(Value.string))] })
    }
}

func formatPhoneNumber(_ number: String) -> String { ClientPhone.format(number) }

final class ClientAuth {
    let account: UnauthorizedAccount
    let root: Screen
    private static let documents = ["loading": "auth.loading", "token": "auth.qr", "phone": "auth.phone", "code": "auth.code", "password": "auth.password", "email": "auth.email",
                                    "awaitingReset": "auth.awaitingreset", "signup": "auth.signup", "word": "auth.word", "emailSetup": "auth.emailsetup"]
    private let steps: [String: Screen]
    private let backend: LoomAppDataAuthBackend
    private let secrets: ClientSecrets
    private let updates: Disposable
    private var shown = ""
    private let code = ClientCode()

    init(_ app: ClientApp, account: UnauthorizedAccount) throws {
        self.account = account
        let anonymous = app.strings.localized("Login.AnonymousNumbers"), secrets = ClientSecrets()
        let hooks = LoomAppDataAuthHooks(
            apiId: app.session.apiId, apiHash: app.session.apiHash, appName: "Telegram", languageCode: .single(SystemLanguage.current.code), currentLanguage: { SystemLanguage.current.code }, formatPhone: ClientPhone.format,
            openProxy: { [weak app] _, _ in app?.proxies?.show() }, pickPhoto: { _, _ in }, removePhoto: {}, presentationAnchor: { nil },
            bindSecret: { key, _, submit, _ in secrets.bind(key, submit) }, countries: { ClientPhone.values($0, anonymous: anonymous) })
        let backend = LoomAppDataAuthBackend(account: account, accountManager: app.session.manager, activeAccounts: app.session.activeAccounts,
                                             otherAccountPhoneNumbers: app.session.otherAccountPhoneNumbers,
                                             switchToAccount: { [weak session = app.session] in session?.switchToAccount($0) }, hooks: hooks)
        let scope: (LoomAppDataScope) -> (any LoomAppDataBackend)? = { [weak backend] in $0 == .auth ? backend : nil }
        let steps = try Self.documents.mapValues { try app.screen($0, backend: scope, libraries: { _ in }) }
        (self.secrets, self.backend, self.steps) = (secrets, backend, steps)
        root = try app.screen("auth.root", backend: scope, libraries: { libraries in
            libraries.implementSource("app.update") { _, _, emit in
                emit(["status": "unavailable", "critical": false, "store": false])
                return {}
            }
        })
        updates = managedAppConfigurationUpdates(accountManager: app.session.manager, network: account.network).start()
        secrets.steps = steps
        for screen in steps.values { screen.submitted = { [weak secrets] in secrets?.submit($0, $1) } }
        root.embedded = { [weak self] name in name.hasPrefix("authStep:") ? self?.step(String(name.dropFirst(9))) : nil }
        steps["token"]?.draw { [weak self] name, canvas, rect in self?.draw(name, canvas, rect) ?? false }
    }

    deinit { updates.dispose() }

    private func step(_ name: String) -> Screen? {
        if name != shown {
            shown = name
            DispatchQueue.main.async { [weak self] in self?.appear(name) }
        }
        return steps[name]
    }

    private func appear(_ name: String) {
        guard name == shown, let screen = steps[name] else { return }
        screen.send("willAppear")
        let fields = ["phone": "phoneNumber", "code": "auth.code", "password": "auth.password", "email": "auth.email", "word": "auth.word", "emailSetup": "email", "signup": "first"]
        guard let field = fields[name], !screen.focus(on: field) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if self?.shown == name { screen.focus(on: field) }
        }
    }

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        let blue = Ink(rgb: 0x2ea6ff), white = Ink(1, 1, 1)
        switch name {
        case "auth:qr-matrix": return true
        case "auth:qr-airplane":
            let side = Double(rect.width), x = Double(rect.minX), y = Double(rect.minY)
            canvas.fill(rect, Radii(side / 2), blue)
            loom_path_begin()
            canvas.move(x + side * 0.22, y + side * 0.49)
            for (dx, dy) in [(0.76, 0.27), (0.67, 0.74), (0.5, 0.62), (0.42, 0.7), (0.4, 0.56)] { canvas.line(x + side * dx, y + side * dy) }
            loom_path_close()
            loom_path_fill(white.faded(canvas.alpha).packed, false)
            return true
        default:
            guard name.hasPrefix("authQr:") else { return false }
            return code.draw(String(name.dropFirst(7)), canvas, rect, badge: true)
        }
    }
}

final class ClientSecrets {
    var steps: [String: Screen] = [:]
    private var submits: [String: (String) -> Void] = [:]

    func bind(_ key: String, _ submit: @escaping (String) -> Void) -> LoomAppDataAuthSecret? {
        submits[key] = submit
        func screen() -> Screen? { steps[String(key.dropFirst("auth.".count))] }
        return LoomAppDataAuthSecret(text: { screen()?.text(key) ?? "" }, submit: { screen()?.submit(key) }, clear: { screen()?.setText(key, "") }, fill: { text, send in
            screen()?.setText(key, text)
            if send { screen()?.submit(key) }
        }, isAttached: { screen()?.holds(key) ?? false })
    }

    func submit(_ key: String, _ text: String) { submits[key]?(text) }
}
