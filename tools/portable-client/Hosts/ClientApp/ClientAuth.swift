import CLoomHost
import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientPhone {
    static var countries = Auth_CountryManager([])

    static func format(_ number: String) -> String {
        let digits = number.filter { $0.isASCII && $0.isNumber }
        guard let match = countries.match(digits: digits) else { return digits.isEmpty ? number : "+" + digits }
        return "+\(match.code.code) " + PhoneNumberPattern.format(String(digits.dropFirst(match.code.code.count)), code: match.code).trimmingCharacters(in: .whitespaces)
    }
}

func formatPhoneNumber(_ number: String) -> String { ClientPhone.format(number) }

final class ClientAuth {
    let account: UnauthorizedAccount
    let root: Screen
    private static let documents = ["loading": "auth.loading", "token": "auth.qr", "phone": "auth.phone", "code": "auth.code", "password": "auth.password", "email": "auth.email",
                                    "awaitingReset": "auth.awaitingreset", "signup": "auth.signup", "word": "auth.word", "emailSetup": "auth.emailsetup"]
    private let steps: [String: Screen]
    private let phone: ClientPhoneFields
    private let backend: LoomAppDataAuthBackend
    private let secrets: ClientSecrets
    private let updates: Disposable
    private var shown = ""
    private let code = ClientCode()

    init(_ app: ClientApp, account: UnauthorizedAccount) throws {
        self.account = account
        let phone = ClientPhoneFields(anonymous: app.strings.localized("Login.AnonymousNumbers")), secrets = ClientSecrets()
        let hooks = LoomAppDataAuthHooks(
            apiId: app.session.apiId, apiHash: app.session.apiHash, appName: "Telegram", languageCode: .single("en"), currentLanguage: { "en" }, formatPhone: ClientPhone.format,
            openProxy: { [weak app] _, _ in app?.proxies?.show() }, pickPhoto: { _, _ in }, removePhoto: {}, presentationAnchor: { nil },
            bindSecret: { key, _, submit, _ in secrets.bind(key, submit) }, phone: phone.hooks)
        let backend = LoomAppDataAuthBackend(account: account, accountManager: app.session.manager, activeAccounts: app.session.activeAccounts,
                                             otherAccountPhoneNumbers: app.session.otherAccountPhoneNumbers,
                                             switchToAccount: { [weak session = app.session] in session?.switchToAccount($0) }, hooks: hooks)
        let scope: (LoomAppDataScope) -> (any LoomAppDataBackend)? = { [weak backend] in $0 == .auth ? backend : nil }
        let steps = try Self.documents.mapValues { try app.screen($0, backend: scope, libraries: { _ in }) }
        (self.phone, self.secrets, self.backend, self.steps) = (phone, secrets, backend, steps)
        root = try app.screen("auth.root", backend: scope, libraries: { libraries in
            libraries.implementSource("app.update") { _, _, emit in
                emit(["status": "unavailable", "critical": false, "store": false])
                return {}
            }
        })
        updates = managedAppConfigurationUpdates(accountManager: app.session.manager, network: account.network).start()
        phone.attach(steps["phone"])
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
        let fields = ["phone": phone.preferred, "code": "auth.code", "password": "auth.password", "email": "auth.email", "word": "auth.word", "emailSetup": "email", "signup": "first"]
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

final class ClientPhoneFields {
    private static let names: [String: AuthPhoneField] = ["phoneCode": .code, "phoneNumber": .number]
    private let model = AuthPhoneInputModel()
    private let anonymous: String
    private weak var screen: Screen?
    private var values: Value = .list([])
    private var countries: [Country] = []
    private var typed = false
    private var locked = false
    private var changed: () -> Void = {}
    private var submitted: (String) -> Void = { _ in }

    init(anonymous: String) { self.anonymous = anonymous }

    var preferred: String { name(model.preferredField) }

    private func name(_ field: AuthPhoneField) -> String { field == .code ? "phoneCode" : "phoneNumber" }

    var hooks: LoomAppDataAuthPhone {
        LoomAppDataAuthPhone(setCountries: setCountries, setEntry: { [weak self] in self?.model.setEntry(countryCode: $0, number: $1) }, setExternal: { [weak self] in
            guard let self else { return }
            self.apply(self.model.setExternal($0))
        }, setLocked: { [weak self] in self?.locked = $0 }, selectCountry: { [weak self] in
            if self?.model.selectCountry(id: $0) == true { self?.refresh() }
        }, submit: { [weak self] in self?.submit() }, refresh: { [weak self] in self?.refresh() }, state: { [weak self] in self?.state ?? [:] },
        onChange: { [weak self] in self?.changed = $0 }, onSubmit: { [weak self] in self?.submitted = $0 })
    }

    func attach(_ screen: Screen?) {
        self.screen = screen
        screen?.typed = { [weak self] key, text, caret in
            guard let self, let field = Self.names[key] else { return }
            if let change = self.model.handle(.edit(field, text: text, caret: caret), locked: self.locked) { self.apply(change) } else { self.refresh() }
        }
        screen?.pressed = { [weak self] key, name, selection in
            guard let self, let field = Self.names[key] else { return false }
            let event: AuthPhoneInputEvent
            switch name {
            case "enter": event = .submit(field)
            case "tab": event = .tab(field)
            case "backspace" where field == .number: event = .backspace(selection: NSRange(location: selection.lowerBound, length: selection.count))
            default: return false
            }
            let change = self.model.handle(event, locked: self.locked)
            self.apply(change)
            return change != nil
        }
        refresh()
    }

    private func setCountries(_ countries: [Country]) {
        guard countries != self.countries else { return }
        self.countries = countries
        ClientPhone.countries = Auth_CountryManager(countries)
        values = .list(countries.map(value))
        model.setCountries(countries)
    }

    private func value(_ country: Country) -> Value {
        let names = Auth_CountryManager.localizedNames(for: country, locale: Locale(identifier: "en"), anonymousNumbersName: anonymous)
        let flag = country.id.count == 2 && country.id != "FT" && country.id != "TG" || country.id == "TG" && country.countryCodes.first?.code != "999"
            ? String(String.UnicodeScalarView(country.id.uppercased().unicodeScalars.compactMap { UnicodeScalar(0x1f1a5 + $0.value) })) : ""
        return ["id": .string(country.id), "name": .string(names.display), "sortName": .string(names.sort), "hidden": .bool(country.hidden), "flag": .string(flag),
                "dialingCodes": .list(country.countryCodes.map { .string($0.code) })]
    }

    private var state: [String: Value] {
        let width = screen.map { screen in Double(screen.text([Span(text: model.code, face: screen.face(FontSpec(size: 14)))]).size.width) + 6 } ?? 40
        return ["countries": values, "country": model.selected.map(value) ?? .null, "countryResolved": .bool(model.hasResolvedCountry), "codeWidth": .double(width.rounded(.up)),
                "numberPattern": model.numberPattern.map(Value.string) ?? .null, "numberLength": .int(model.number.count), "typed": .bool(typed)]
    }

    private func submit() {
        if !locked { submitted(model.readyValue) }
    }

    private func refresh() {
        screen?.setText("phoneCode", model.code)
        screen?.setText("phoneNumber", model.number)
        changed()
    }

    private func apply(_ change: AuthPhoneInputChange?) {
        guard let change else { return }
        if let reported = change.reported { typed = !reported.isEmpty }
        if change.refreshes { refresh() }
        if change.submits { submit() }
        if let focus = change.focus { screen?.focus(on: name(focus), selectAll: change.focusSelectsAll) }
        if let caret = change.numberCaret { screen?.setText("phoneNumber", model.number, caret: caret) }
    }
}

struct ApplicationSharedPreferencesKeys {
    static let appConfiguration = applicationSpecificPreferencesKey(39)
}
