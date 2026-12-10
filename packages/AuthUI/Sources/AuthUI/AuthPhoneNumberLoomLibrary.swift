import Cocoa
import SwiftSignalKit
import TelegramCore
import TGUIKit
import TelegramUtils
import TelegramTheme
import PhoneInputComponents
import PhoneNumberUtils
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_PhoneNumberSession {
    fileprivate struct Entry: Equatable {
        let code: Int32
        let number: String
    }

    fileprivate final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        let fields = AuthPhoneFields()
        var record: [String: Value] = [:]
        var countries: [Country] = []
        var countriesLocale = ""
        var countryValues: Value = .list([])
        var entry: Entry?
        var takeToken: (() -> Void)?
        var takeNext: ((String) -> Void)?
        var loginWithPasskey: (() -> Void)?

        func publish() {
            guard !record.isEmpty else { return }
            var record = self.record
            record["countries"] = countryValues
            record["country"] = fields.model.selected.map { Auth_PhoneNumberSession.countryValue($0, locale: appAppearance.locale) } ?? .null
            record["countryResolved"] = .bool(fields.model.hasResolvedCountry)
            record["codeWidth"] = .double(Double(fields.codeWidth))
            record["typed"] = .bool(fields.typed)
            state.set(.record(record))
        }
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    var fields: AuthPhoneFields {
        inputs.fields
    }

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        inputs.fields.onChange = { [weak inputs] in
            inputs?.publish()
        }
        inputs.fields.onSubmit = { [weak inputs] value in
            inputs?.takeNext?(value)
        }
        libraries.implementSource("authPhone.state") { _, _, update in
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        libraries.implementAction("authPhone.selectCountry") { args, _ in
            guard let id = args.first?.asString else { return }
            inputs.fields.selectCountry(id: id)
        }
        libraries.implementAction("authPhone.submit") { _, _ in
            inputs.fields.submit()
        }
        libraries.implementAction("authPhone.qr") { _, _ in
            inputs.takeToken?()
        }
        libraries.implementAction("authPhone.passkey") { _, _ in
            inputs.loginWithPasskey?()
        }
        self.libraries = libraries
    }

    public func set(number: String) {
        inputs.fields.setExternal(number)
    }

    public func update(_ locked: Bool, state: UnauthorizedAccountStateContents, countries: [Country], error: AuthorizationCodeRequestError?, qrEnabled: Bool, passkeyAvailable: Bool, takeToken: @escaping () -> Void, takeNext: @escaping (String) -> Void, loginWithPasskey: @escaping () -> Void) {
        inputs.takeToken = takeToken
        inputs.takeNext = takeNext
        inputs.loginWithPasskey = loginWithPasskey
        let entry: Entry?
        if case let .phoneEntry(countryCode, number) = state {
            entry = Entry(code: countryCode, number: number)
        } else {
            entry = nil
        }
        let locale = appAppearance.locale
        let countriesChanged = inputs.countries != countries || inputs.countriesLocale != locale.identifier
        if countriesChanged {
            inputs.countries = countries
            inputs.countriesLocale = locale.identifier
            inputs.countryValues = .list(countries.map { Self.countryValue($0, locale: locale) })
            inputs.fields.setCountries(countries)
        }
        inputs.fields.locked = locked
        if inputs.entry != entry || countriesChanged {
            inputs.entry = entry
            if let entry {
                inputs.fields.model.setEntry(countryCode: entry.code, number: entry.number)
            }
        }
        let errorCode: String
        switch error {
        case .invalidPhoneNumber: errorCode = "invalidPhoneNumber"
        case .limitExceeded: errorCode = "limitExceeded"
        case .phoneBanned: errorCode = "phoneBanned"
        case .generic: errorCode = "generic"
        case .phoneLimitExceeded: errorCode = "phoneLimitExceeded"
        case .timeout: errorCode = "timeout"
        case .appOutdated: errorCode = "appOutdated"
        case nil: errorCode = ""
        }
        inputs.record = [
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": .string(errorCode),
            "qrEnabled": .bool(qrEnabled),
            "passkeyAvailable": .bool(passkeyAvailable),
            "appName": .string(appName),
            "separatorHeight": .double(Double(CGFloat.borderSize)),
        ]
        inputs.fields.refresh()
    }

    private static func countryValue(_ country: Country, locale: Locale) -> Value {
        let names = Auth_CountryManager.localizedNames(for: country, locale: locale, anonymousNumbersName: L.login.anonymousNumbers)
        return .record([
            "id": .string(country.id),
            "name": .string(names.display),
            "sortName": .string(names.sort),
            "hidden": .bool(country.hidden),
            "flag": .string(emojiFlagForISOCountryCode(country.id)),
            "dialingCodes": .list(country.countryCodes.map { .string($0.code) }),
        ])
    }
}
