import Foundation
import LoomCore

private let address = SecureIdValue.address(.init(street1: "42 Main Street", street2: "", city: "Paris", state: "", countryCode: "FR", postcode: "75001"))
private let passport = SecureIdRequestedFormFieldValue.passport(selfie: true, translation: true)
private let card = SecureIdRequestedFormFieldValue.idCard(selfie: false, translation: false)
private let license = SecureIdRequestedFormFieldValue.driversLicense(selfie: false, translation: false)
private let statement = SecureIdRequestedFormFieldValue.bankStatement(translation: false)
private let bill = SecureIdRequestedFormFieldValue.utilityBill(translation: false)
private let savedPassport = SecureIdValue.passport(.init(identifier: "P123", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil))
private let name = SecureIdPersonName(firstName: "Jo", lastName: "Martin", middleName: "")

private func details(_ gender: SecureIdGender) -> SecureIdValue {
    .personalDetails(.init(latinName: name, nativeName: name, birthdate: .init(day: 3, month: 2, year: 1990), countryCode: "FR", residenceCountryCode: "FR", gender: gender))
}

private func remote(_ id: Int64) -> SecureIdVerificationDocument {
    .remote(.init(id: id, timestamp: 1_700_000_000, fileHash: Data([UInt8(id)])))
}

public let mainScenarios = [
    "loading", "empty", "create-password", "password-settings", "password-request", "email-pending",
    "settings-empty", "settings-filled", "settings-empty-contact",
    "request-empty", "request-filled", "request-options", "request-missing-selfie", "request-missing-translation",
    "request-errors", "request-combined", "request-identifier", "request-address-translation", "request-primary-only",
    "password-invalid", "password-limit",
] + [0, 1, 2, 5, 21].map { "scans-\($0)" } + EmailError.allCases.map { "email-" + $0.rawValue }

public func mainFixture(_ scenario: String) -> Value {
    let session = FixtureSession()
    if scenario == "loading" {
        session.passwordData = nil
    } else if scenario == "empty" || scenario == "create-password" {
        session.passwordData = .notSet(pendingEmail: nil)
        if scenario == "empty" { session.botPeer = nil }
    } else if scenario.hasPrefix("settings") {
        session.isSettingsView = true
        if scenario == "settings-filled" {
            session.values = [details(.male), savedPassport, address, .email(.init(email: "jo@example.org")), .phone(.init(phone: "+15550100"))].map(SavedValue.init)
        } else if scenario == "settings-empty-contact" {
            session.values = [.email(.init(email: "")), .phone(.init(phone: ""))].map(SavedValue.init)
        }
    } else if scenario.hasPrefix("email-") {
        session.passwordData = .notSet(pendingEmail: PendingEmail(pattern: "j***@example.org", codeLength: 6))
        if let error = EmailError(rawValue: String(scenario.dropFirst(6))) {
            session.setEmailError(error)
        }
    } else if scenario.hasPrefix("password-") {
        if scenario != "password-settings" { session.encryptedForm = EncryptedForm(termsUrl: nil) }
        if scenario == "password-limit" { session.setPasswordError(.limitExceeded) }
        if scenario == "password-invalid" { session.setPasswordError(.invalid) }
    } else {
        session.passwordSettings = true
        session.encryptedForm = EncryptedForm(termsUrl: scenario == "request-options" ? "" : scenario == "request-filled" ? "https://example.org/terms" : nil)
        var fields: [SecureIdRequestedFormField] = [.just(.address), .just(.personalDetails(nativeName: true)), .just(.email), .just(.phone)]
        if scenario == "request-filled" {
            session.values = [details(.female), address, .email(.init(email: "jo@example.org")), .phone(.init(phone: "+15550100"))].map(SavedValue.init)
        } else if scenario == "request-options" {
            fields = [
                .just(passport), .oneOf([card, license]), .oneOf([passport, card, .internalPassport(selfie: false, translation: false)]),
                .just(statement), .oneOf([statement, bill]), .oneOf([statement, bill, .rentalAgreement(translation: false)]),
                .oneOf([.passportRegistration(translation: false), .temporaryRegistration(translation: false)]),
            ]
        } else if scenario.hasPrefix("scans-") {
            fields = [.oneOf([bill, statement])]
            let scans = Array(repeating: SecureIdVerificationDocumentReference(), count: Int(scenario.dropFirst(6))!)
            session.values = [SavedValue(value: .bankStatement(.init(verificationDocuments: scans, translations: [])))]
        } else if scenario == "request-identifier" {
            fields = [.oneOf([card, .passport(selfie: false, translation: false)])]
            session.values = [SavedValue(value: savedPassport)]
        } else if scenario == "request-address-translation" {
            fields = [.oneOf([bill, .bankStatement(translation: true)])]
            session.values = [SavedValue(value: .bankStatement(.init(verificationDocuments: [], translations: [])))]
        } else if scenario == "request-primary-only" {
            fields = [.just(.personalDetails(nativeName: false)), .just(card), .just(.address), .just(bill)]
            session.values = [details(.female), address].map(SavedValue.init)
        } else if scenario != "request-empty" {
            let needsTranslation = scenario != "request-missing-selfie" && scenario != "request-combined"
            fields = [.just(.address), .oneOf([statement, bill]), .just(.personalDetails(nativeName: true)), .oneOf([.passport(selfie: scenario != "request-combined", translation: needsTranslation), card])]
            session.values = [savedPassport, address, details(.male), .bankStatement(.init(verificationDocuments: [], translations: []))].map(SavedValue.init)
            if scenario == "request-errors" {
                session.errors = [.passport: ["": "Unreadable document"], .address: ["": "Address rejected"]]
            }
        }
        session.decryptedForm = SecureIdForm(requestedFields: fields)
    }
    return session.buildMainRecord()
}

public let addressScenarios = ["inactive", "primary", "relative", "both", "unsaved-document"]
public let identityScenarios = ["inactive", "primary", "passport", "internal-passport", "license", "card", "unknown-language", "no-document", "english"]

public func editorFixture(_ scenario: String, identity: Bool, locale: Locale, zone: TimeZone) -> Value {
    let session = FixtureSession()
    session.timestampFormatter.locale = locale
    session.timestampFormatter.timeZone = zone
    session.timestampFormatter.dateStyle = .medium
    session.timestampFormatter.timeStyle = .short
    if scenario == "inactive" { return identity ? session.buildIdentityRecord() : session.buildAddressRecord() }
    if identity {
        let primary: SecureIdRequestedFormFieldValue? = scenario == "card" ? nil : .personalDetails(nativeName: true)
        let relative: SecureIdRequestedFormFieldValue?
        switch scenario {
        case "primary", "english": relative = nil
        case "license": relative = license
        case "card": relative = card
        case "internal-passport": relative = .internalPassport(selfie: true, translation: true)
        default: relative = passport
        }
        let draft = PassportIdentityDraft(firstName: "", middleName: "", lastName: "", firstNameNative: "", middleNameNative: "", lastNameNative: "", gender: "", birthDay: "", birthMonth: "", birthYear: "", citizenship: "", residence: "", identifier: "", expiryDay: "", expiryMonth: "", expiryYear: "")
        session.activeIdentity = ActiveIdentityContext(field: primary ?? card, primary: primary, relative: relative, isSettingsEdit: false, mrzVersion: 0, loadedDraft: draft)
        session.configuration = Configuration(nativeLanguageByCountry: ["FR": scenario == "english" ? "en" : scenario == "unknown-language" ? "unknown" : "fr"])
        if scenario != "no-document" {
            session.values = [details(scenario == "license" ? .male : .female), savedPassport].map(SavedValue.init)
            if scenario == "card" {
                let saved = SecureIdIDCardValue(identifier: "C456", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil, backSideDocument: nil)
                session.values.append(SavedValue(value: .idCard(saved)))
            }
            if let key = relative?.valueKey {
                session.frontSideFile[key] = remote(1)
                session.backSideFile[key] = remote(2)
                session.selfies[key] = remote(3)
                session.translations[key] = [remote(4), .local((5, .uploading(0.53)))]
                session.errors[key] = ["front_side": "Unreadable page"]
            }
        }
        return session.buildIdentityRecord()
    }
    let relative: SecureIdRequestedFormFieldValue? = scenario == "primary" ? nil : .bankStatement(translation: true)
    let draft = PassportAddressDraft(street1: "", street2: "", city: "", region: "", countryCode: "", postcode: "")
    session.activeAddress = ActiveAddressContext(field: .address, relative: relative, hasMainField: scenario != "relative", isSettingsEdit: false, loadedDraft: draft)
    session.values = [SavedValue(value: address)]
    if scenario != "unsaved-document" {
        session.values.append(SavedValue(value: .bankStatement(.init(verificationDocuments: [], translations: []))))
        session.files[.bankStatement] = [remote(1), .local((2, .uploading(0.53)))]
        session.translations[.bankStatement] = [remote(3), remote(4)]
        session.errors[.bankStatement] = ["file_AQ==": "Unreadable page"]
    }
    return session.buildAddressRecord()
}
