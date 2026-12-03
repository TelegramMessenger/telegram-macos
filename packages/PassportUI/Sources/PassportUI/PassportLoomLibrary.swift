import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AlertsUI
import TelegramMediaUtils
import SecureIdUtils
import TelegramLinks
import PhoneNumberUtils
import TGPassportMRZ
import OCR
import TelegramMediaResources
import FilePanels
import PhoneInputUI
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

private let passportScansLimit: Int = 20
private let passportCountryManager = CountryManager()

private func passportDocId(_ document: SecureIdVerificationDocument) -> String {
    switch document {
    case let .remote(file):
        return "doc_r_\(file.id)"
    case let .local(local):
        return "doc_l_\(local.id)"
    }
}

private func passportDocErrorKey(_ document: SecureIdVerificationDocument) -> String {
    switch document {
    case let .remote(file):
        return "file_\(file.fileHash.base64EncodedString())"
    case .local:
        return ""
    }
}

private func passportMRZ(_ image: NSImage) -> String? {
    guard let path = LocalBundleResources.path(name: "ocr_nn", ext: "bin"), let model = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
        _ = LocalBundleResources.url(name: "ocr_nn", ext: "bin").start()
        return nil
    }
    return recognizeMRZ(image.precomposed(), nil, model)
}

private func passportLoadCountries() -> [(code: String, name: String)] {
    guard let path = Bundle.main.path(forResource: "countries", ofType: nil),
          let filedata = try? String(contentsOfFile: path) else {
        return []
    }
    return filedata.components(separatedBy: "\n").compactMap { line in
        let entry = line.components(separatedBy: ";")
        guard entry.count >= 3 else { return nil }
        return (code: entry[1], name: entry[2])
    }.sorted { $0.name < $1.name }
}

private func passportCountryName(for code: String, countries: [(code: String, name: String)]) -> String {
    countries.first(where: { $0.code == code })?.name ?? passportCountryManager.item(bySmallCountryName: code)?.shortName ?? code
}

private func passportRowIconImage(symbol: String, color: NSColor, scale: CGFloat) -> CGImage? {
    guard #available(macOS 11.0, *) else {
        return nil
    }
    guard let symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)),
          let mask = symbolImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return nil
    }
    return generateImage(NSMakeSize(30, 30), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: .zero, size: size))
        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 7, cornerHeight: 7, transform: nil))
        ctx.fillPath()
        let glyph = symbolImage.size
        let rect = CGRect(x: (size.width - glyph.width) / 2, y: (size.height - glyph.height) / 2, width: glyph.width, height: glyph.height)
        ctx.clip(to: rect, mask: mask)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(rect)
    }, scale: scale)
}

private final class PassportImageImports {
    enum Kind: Hashable { case front, back, selfie }

    private struct Key: Hashable {
        let field: SecureIdValueKey
        let kind: Kind
    }

    private let disposables = DisposableDict<Key>()
    private var isDisposed = false

    func load(file: String, field: SecureIdValueKey, kind: Kind, completion: @escaping (NSImage) -> Void) {
        start(isolatedImageSignal(URL(fileURLWithPath: file)), field: field, kind: kind) { image in
            if let image { completion(image) }
        }
    }

    func loadTemporary(file: String, field: SecureIdValueKey, kind: Kind, completion: @escaping (String) -> Void) {
        let signal = isolatedImageSignal(URL(fileURLWithPath: file)) |> mapToSignal { image -> Signal<String, NoError> in
            guard let image else { return .complete() }
            return putToTemp(image: image)
        }
        start(signal, field: field, kind: kind, completion: completion)
    }

    private func start<Value>(_ signal: Signal<Value, NoError>, field: SecureIdValueKey, kind: Kind, completion: @escaping (Value) -> Void) {
        guard !isDisposed else { return }
        let disposable = MetaDisposable()
        disposables.set(disposable, forKey: Key(field: field, kind: kind))
        disposable.set((signal |> deliverOnMainQueue).start(next: completion))
    }

    func cancel(field: SecureIdValueKey, kind: Kind) {
        disposables.set(nil, forKey: Key(field: field, kind: kind))
    }

    func reset() {
        isDisposed = false
    }

    func dispose() {
        isDisposed = true
        disposables.dispose()
    }

    deinit {
        disposables.dispose()
    }
}

private struct PassportFieldRequest: Equatable {
    let primary: SecureIdRequestedFormFieldValue
    let secondary: SecureIdRequestedFormFieldValue?
    let fillPrimary: Bool
    let relative: [SecureIdRequestedFormFieldValue]
    let value: SecureIdValue?
    let relativeValue: SecureIdValue?
}

private struct PassportAddressDraft: Equatable {
    var street1: String
    var street2: String
    var city: String
    var region: String
    var countryCode: String
    var postcode: String
}

private struct PassportIdentityDraft: Equatable {
    var firstName: String
    var middleName: String
    var lastName: String
    var firstNameNative: String
    var middleNameNative: String
    var lastNameNative: String
    var gender: String
    var birthDay: String
    var birthMonth: String
    var birthYear: String
    var citizenship: String
    var residence: String
    var identifier: String
    var expiryDay: String
    var expiryMonth: String
    var expiryYear: String
}

private struct ActiveAddressContext {
    let field: SecureIdRequestedFormFieldValue
    let relative: SecureIdRequestedFormFieldValue?
    let hasMainField: Bool
    let isSettingsEdit: Bool
    var loadedDraft: PassportAddressDraft
}

private struct ActiveIdentityContext {
    let field: SecureIdRequestedFormFieldValue
    let primary: SecureIdRequestedFormFieldValue?
    let relative: SecureIdRequestedFormFieldValue?
    let isSettingsEdit: Bool
    var residenceOverride: String?
    var mrzDraft: PassportIdentityDraft?
    var mrzVersion: Int
    var loadedDraft: PassportIdentityDraft
}

private final class PassportSession {
    let context: any AccountContextProtocol
    let peer: Peer
    let request: inAppSecureIdRequest?
    let encryptedForm: EncryptedSecureIdForm?
    let mediaImages: LoomMediaImages
    let avatars: LoomPeerAvatars
    let countries: [(code: String, name: String)]

    private var botPeer: Peer?
    private var decryptedForm: SecureIdForm?
    private var passwordData: TwoStepVerificationConfiguration?
    private var passwordSettings: TwoStepVerificationSettings?
    private var passwordResult: UpdateTwoStepVerificationPasswordResult?
    private var accessContext: SecureIdAccessContext?
    private var verifyDocumentContext: SecureIdVerificationDocumentsContext?
    private var configuration: SecureIdConfiguration?
    private var values: [SecureIdValueWithContext] = []
    private var files: [SecureIdValueKey: [SecureIdVerificationDocument]] = [:]
    private var translations: [SecureIdValueKey: [SecureIdVerificationDocument]] = [:]
    private var selfies: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    private var frontSideFile: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    private var backSideFile: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    private var errors: [SecureIdValueKey: [String: String]] = [:]
    private var isSettingsView: Bool = false
    private var emptyErrors: Bool = false
    private var tmpPwd: String?
    private var temporaryPasswordMismatch: String?
    private var typedSecretMismatch: String?
    private var passwordError: String?
    private var emailCodeError: String?
    private var pendingEmailVerify: (email: String, length: Int32, payload: SecureIdPrepareEmailVerificationPayload)?
    private var pendingPhoneVerify: (phone: String, payload: SecureIdPreparePhoneVerificationPayload)?
    private var phoneCountries: [Country] = []
    private var phoneFields = AuthPhoneFields()
    private var activeAddress: ActiveAddressContext?
    private var activeIdentity: ActiveIdentityContext?
    private var requestMap: [String: PassportFieldRequest] = [:]
    private var authorized: Bool = false
    private var cancelled: Bool = false
    private var started: Bool = false

    private let imageImports = PassportImageImports()
    private let configDisposable = MetaDisposable()
    private let passwordConfigDisposable = MetaDisposable()
    private let botPeerDisposable = MetaDisposable()
    private let checkPasswordDisposable = MetaDisposable()
    private let emailActivationDisposable = MetaDisposable()
    private let emailVerifyDisposable = MetaDisposable()
    private let phoneVerifyDisposable = MetaDisposable()
    private let phoneCountriesDisposable = MetaDisposable()
    private let saveDisposable = MetaDisposable()
    private let authorizeDisposable = MetaDisposable()
    private let recoverDisposable = MetaDisposable()
    private let appearanceDisposable = MetaDisposable()

    private var mainListeners: [UUID: (Value) -> Void] = [:]
    private var emailListeners: [UUID: (Value) -> Void] = [:]
    private var phoneListeners: [UUID: (Value) -> Void] = [:]
    private var addressListeners: [UUID: (Value) -> Void] = [:]
    private var identityListeners: [UUID: (Value) -> Void] = [:]

    private let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeZone = NSTimeZone.local
        f.timeStyle = .short
        return f
    }()

    private let mrzDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    init(context: any AccountContextProtocol, peer: Peer, request: inAppSecureIdRequest?, form: EncryptedSecureIdForm?) {
        self.context = context
        self.peer = peer
        self.request = request
        self.encryptedForm = form
        self.tmpPwd = context.temporaryPassword
        self.countries = passportLoadCountries()
        let (avatars, mediaImages) = PassportLoomLibrary.makeImages(account: context.account)
        self.avatars = avatars
        self.mediaImages = mediaImages
    }

    deinit {
        configDisposable.dispose()
        passwordConfigDisposable.dispose()
        botPeerDisposable.dispose()
        checkPasswordDisposable.dispose()
        emailActivationDisposable.dispose()
        emailVerifyDisposable.dispose()
        phoneVerifyDisposable.dispose()
        phoneCountriesDisposable.dispose()
        saveDisposable.dispose()
        authorizeDisposable.dispose()
        recoverDisposable.dispose()
        appearanceDisposable.dispose()
        imageImports.dispose()
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        if let form = encryptedForm {
            botPeerDisposable.set((context.account.postbox.loadedPeerWithId(form.peerId) |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self else { return }
                self.botPeer = peer
                self.avatars.update([peer])
                self.notifyMain()
            }))
        }
        configDisposable.set((secureIdConfiguration(postbox: context.account.postbox, network: context.account.network) |> deliverOnMainQueue).start(next: { [weak self] config in
            guard let self else { return }
            self.configuration = config
            self.notifyAll()
        }))
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.notifyAll()
        }))
        passwordConfigDisposable.set((context.engine.auth.twoStepVerificationConfiguration() |> deliverOnMainQueue).start(next: { [weak self] config in
            guard let self else { return }
            self.passwordData = config
            self.notifyMain()
            if let pwd = self.tmpPwd {
                self.verifyPassword(pwd, completion: { [weak self] result in
                    guard let self else { return }
                    if result != "ok" {
                        if result == "secretMismatch" {
                            self.temporaryPasswordMismatch = pwd
                        }
                        self.context.resetTemporaryPwd()
                        self.tmpPwd = nil
                        self.notifyMain()
                    }
                })
            }
        }))
    }

    func subscribeMain(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        mainListeners[id] = update
        startIfNeeded()
        update(buildMainRecord())
        return { [weak self] in self?.mainListeners.removeValue(forKey: id) }
    }

    func subscribeEmail(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        emailListeners[id] = update
        update(buildEmailRecord())
        return { [weak self] in self?.emailListeners.removeValue(forKey: id) }
    }

    func subscribePhone(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        phoneListeners[id] = update
        if !phoneCountries.contains(where: { !$0.hidden }) {
            phoneCountriesDisposable.set((context.engine.localization.getCountriesList(accountManager: context.sharedContext.accountManager, langCode: appAppearance.language.baseLanguageCode) |> deliverOnMainQueue).start(next: { [weak self] list in
                guard let self else { return }
                self.phoneCountries = list
                self.phoneFields.setCountries(list)
                self.phoneFields.refresh()
            }))
        }
        update(buildPhoneRecord())
        return { [weak self] in self?.phoneListeners.removeValue(forKey: id) }
    }

    func subscribeAddress(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        addressListeners[id] = update
        update(buildAddressRecord())
        return { [weak self] in self?.addressListeners.removeValue(forKey: id) }
    }

    func subscribeIdentity(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        identityListeners[id] = update
        update(buildIdentityRecord())
        return { [weak self] in self?.identityListeners.removeValue(forKey: id) }
    }

    private func notifyMain() {
        let value = buildMainRecord()
        for f in mainListeners.values { f(value) }
    }

    private func notifyEmail() {
        let value = buildEmailRecord()
        for f in emailListeners.values { f(value) }
    }

    private func notifyPhone() {
        let value = buildPhoneRecord()
        for f in phoneListeners.values { f(value) }
    }

    private func notifyAddress() {
        let value = buildAddressRecord()
        for f in addressListeners.values { f(value) }
    }

    private func notifyIdentity() {
        let value = buildIdentityRecord()
        for f in identityListeners.values { f(value) }
    }

    private func notifyAll() {
        notifyMain()
        notifyEmail()
        notifyPhone()
        notifyAddress()
        notifyIdentity()
    }

    private func searchValue(_ key: SecureIdValueKey) -> SecureIdValue? {
        values.first(where: { $0.value.isSame(of: key) })?.value
    }

    private func syncDocumentContext() {
        let allTranslations = translations.values.reduce([], +)
        let allFiles = files.values.reduce(Array(selfies.values) + Array(frontSideFile.values) + Array(backSideFile.values) + allTranslations, +)
        verifyDocumentContext?.stateUpdated(allFiles)
        registerMediaThumbnails(allFiles)
    }

    private func registerMediaThumbnails(_ docs: [SecureIdVerificationDocument]) {
        guard let accessContext else { return }
        var items: [String: LoomMediaImages.Item] = [:]
        for doc in docs {
            let docId = passportDocId(doc)
            let docValue = SecureIdDocumentValue(document: doc, context: accessContext, stableId: AnyHashable(docId))
            let image = docValue.image
            let account = context.account
            items["passport_\(docId)"] = LoomMediaImages.Item(media: image, dimensions: CGSize(width: 60, height: 50), signal: { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: ImageMediaReference.standalone(media: image), scale: scale, small: true, secureIdAccessContext: accessContext)
            })
            _ = chatMessagePhotoInteractiveFetched(account: account, imageReference: ImageMediaReference.standalone(media: image)).start()
        }
        if !items.isEmpty {
            mediaImages.update(items)
        }
    }

    private func applyUpdatedValues(_ newValues: [SecureIdValueWithContext], replacing: Bool) {
        if replacing {
            values = []
            files = [:]
            translations = [:]
            selfies = [:]
            frontSideFile = [:]
            backSideFile = [:]
        }
        for value in newValues {
            if let index = values.firstIndex(where: { value.value.isSame(of: $0.value) }) {
                values[index] = value
            } else {
                values.append(value)
            }
            let key = value.value.key
            if let docs = value.value.verificationDocuments {
                files[key] = docs.compactMap { ref in
                    if case let .remote(file) = ref { return .remote(file) }
                    return nil
                }
            }
            if let selfie = value.value.selfieVerificationDocument {
                if case let .remote(file) = selfie { selfies[key] = .remote(file) } else { selfies[key] = nil }
            }
            if let front = value.value.frontSideVerificationDocument {
                if case let .remote(file) = front { frontSideFile[key] = .remote(file) } else { frontSideFile[key] = nil }
            }
            if let back = value.value.backSideVerificationDocument {
                if case let .remote(file) = back { backSideFile[key] = .remote(file) } else { backSideFile[key] = nil }
            }
            if let trans = value.value.translations {
                translations[key] = trans.compactMap { ref in
                    if case let .remote(file) = ref { return .remote(file) }
                    return nil
                }
            }
        }
        for key in Array(files.keys) where !values.contains(where: { $0.value.key == key }) {
            files[key] = []
        }
        syncDocumentContext()
    }

    private func applyRemovedValue(_ key: SecureIdValueKey) {
        values.removeAll(where: { $0.value.key == key })
        files.removeValue(forKey: key)
        translations.removeValue(forKey: key)
        selfies.removeValue(forKey: key)
        frontSideFile.removeValue(forKey: key)
        backSideFile.removeValue(forKey: key)
        syncDocumentContext()
    }

    private func updateFileState(id: Int64, state: SecureIdVerificationLocalDocumentState) {
        for (key, list) in files {
            var updated = list
            for i in 0 ..< updated.count where updated[i].id.hashValue == id {
                if case var .local(doc) = updated[i] {
                    doc.state = state
                    updated[i] = .local(doc)
                    files[key] = updated
                    break
                }
            }
        }
        for (key, value) in selfies where value.id.hashValue == id {
            if case var .local(doc) = value {
                doc.state = state
                selfies[key] = .local(doc)
            }
        }
        for (key, value) in frontSideFile where value.id.hashValue == id {
            if case var .local(doc) = value {
                doc.state = state
                frontSideFile[key] = .local(doc)
            }
        }
        for (key, value) in backSideFile where value.id.hashValue == id {
            if case var .local(doc) = value {
                doc.state = state
                backSideFile[key] = .local(doc)
            }
        }
        for (key, list) in translations {
            var updated = list
            for i in 0 ..< updated.count where updated[i].id.hashValue == id {
                if case var .local(doc) = updated[i] {
                    doc.state = state
                    updated[i] = .local(doc)
                    translations[key] = updated
                    break
                }
            }
        }
        notifyAddress()
        notifyIdentity()
    }

    private func makeVerifyDocumentContext(_ ctx: SecureIdAccessContext) -> SecureIdVerificationDocumentsContext {
        SecureIdVerificationDocumentsContext(engine: context.engine, context: ctx, update: { [weak self] id, state in
            self?.updateFileState(id: id, state: state)
        })
    }

    private func parseFormErrors(_ form: SecureIdForm) -> [SecureIdValueKey: [String: String]] {
        var result: [SecureIdValueKey: [String: String]] = [:]
        for value in form.values {
            var cErrors = result[value.value.key] ?? [:]
            for (eKey, eValue) in value.errors {
                switch eKey {
                case let .field(field):
                    switch field {
                    case let .address(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    case let .driversLicense(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    case let .idCard(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    case let .passport(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    case let .personalDetails(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    case let .internalPassport(f):
                        cErrors[PassportLoomLibrary.mapFieldKey(f.rawValue)] = eValue
                    }
                case .files:
                    cErrors["scan"] = eValue
                case let .file(hash):
                    cErrors["file_\(hash.base64EncodedString())"] = eValue
                case .selfie:
                    cErrors["selfie"] = eValue
                case .frontSide:
                    cErrors["front_side"] = eValue
                case .backSide:
                    cErrors["reverse_side"] = eValue
                case let .translationFile(hash):
                    cErrors["file_\(hash.base64EncodedString())"] = eValue
                case .translationFiles:
                    cErrors["translation"] = eValue
                case let .value(valueKey):
                    if valueKey == value.value.key {
                        cErrors[""] = eValue
                    }
                }
            }
            result[value.value.key] = cErrors
        }
        return result
    }

    private func clearErrors(for key: SecureIdValueKey) {
        errors.removeValue(forKey: key)
        switch key {
        case .address:
            for k: SecureIdValueKey in [.rentalAgreement, .utilityBill, .bankStatement, .passportRegistration, .temporaryRegistration] {
                errors.removeValue(forKey: k)
            }
        case .personalDetails:
            for k: SecureIdValueKey in [.passport, .driversLicense, .idCard, .internalPassport] {
                errors.removeValue(forKey: k)
            }
        default:
            break
        }
    }

    private func buildMainRecord() -> Value {
        let botName = botPeer?.displayTitle ?? ""
        let botAvatar = botPeer.map { LoomPeerAvatars.name($0.id) } ?? ""
        guard let passwordData else {
            return PassportLoomLibrary.mainRecord(mode: "loading", isRequest: encryptedForm != nil, botName: botName, botAvatar: botAvatar)
        }
        let hasPendingEmail: Bool
        switch passwordData {
        case let .notSet(pendingEmail), let .set(_, _, pendingEmail, _, _):
            hasPendingEmail = pendingEmail != nil
        }
        if isSettingsView {
            let pdKeys: [SecureIdValueKey] = [.personalDetails, .idCard, .passport, .driversLicense, .internalPassport]
            let pdDesc = values.map(\.value).filter { pdKeys.contains($0.key) }.map { $0.key.requestFieldType.rawValue }.joined(separator: ", ")
            let aKeys: [SecureIdValueKey] = [.address, .rentalAgreement, .utilityBill, .bankStatement, .passportRegistration, .temporaryRegistration]
            let aDesc = values.map(\.value).filter { aKeys.contains($0.key) }.map { $0.key.requestFieldType.rawValue }.joined(separator: ", ")
            let pValue: String? = values.first(where: { $0.value.key == .phone }).flatMap {
                if case let .phone(v) = $0.value { return formatPhoneNumber(v.phone) }
                return nil
            }
            let eValue: String? = values.first(where: { $0.value.key == .email }).flatMap {
                if case let .email(v) = $0.value { return v.email }
                return nil
            }
            let saved: [Value] = [
                .record(["id": .string("personalDetails"), "title": .string(L.secureId.identityDocument), "desc": .string(pdDesc.isEmpty ? L.secureId.requestPermissionIdentityEmpty : pdDesc), "icon": .string("passportIcon:identity")]),
                .record(["id": .string("address"), "title": .string(L.secureId.residentialAddress), "desc": .string(aDesc.isEmpty ? L.secureId.requestPermissionAddressEmpty : aDesc), "icon": .string("passportIcon:address")]),
                .record(["id": .string("phone"), "title": .string(L.secureId.phoneNumber), "desc": .string(pValue ?? L.secureId.requestPermissionPhoneEmpty), "icon": .string("passportIcon:phone")]),
                .record(["id": .string("email"), "title": .string(L.secureId.email), "desc": .string(eValue ?? L.secureId.requestPermissionEmailEmpty), "icon": .string("passportIcon:email")]),
            ]
            return PassportLoomLibrary.mainRecord(mode: "settings", isRequest: false, hasPendingEmail: hasPendingEmail, hasValues: !values.isEmpty, savedFields: saved)
        }
        if passwordSettings == nil {
            switch passwordData {
            case let .notSet(pendingEmail):
                if let pendingEmail {
                    return PassportLoomLibrary.mainRecord(mode: "emailCode", isRequest: encryptedForm != nil, hasPendingEmail: true, pendingPattern: pendingEmail.pattern, pendingCodeLength: Int(pendingEmail.codeLength ?? 0), emailCodeError: emailCodeError ?? "")
                }
                if let botPeer {
                    return PassportLoomLibrary.mainRecord(mode: "createPassword", isRequest: encryptedForm != nil, botName: botPeer.displayTitle, botAvatar: LoomPeerAvatars.name(botPeer.id))
                }
                return PassportLoomLibrary.mainRecord(mode: encryptedForm == nil ? "empty" : "loading", isRequest: encryptedForm != nil)
            case let .set(_, hasRecoveryEmail, _, _, _):
                if tmpPwd != nil {
                    return PassportLoomLibrary.mainRecord(mode: "loading", isRequest: encryptedForm != nil, hasPendingEmail: hasPendingEmail)
                }
                return PassportLoomLibrary.mainRecord(mode: "password", isRequest: encryptedForm != nil, hasRecoveryEmail: hasRecoveryEmail, hasPendingEmail: hasPendingEmail, botName: botName, botAvatar: botAvatar, passwordError: passwordError ?? "", temporaryPasswordMismatch: temporaryPasswordMismatch != nil)
            }
        }
        guard let form = decryptedForm, let botPeer else {
            return PassportLoomLibrary.mainRecord(mode: "loading", isRequest: encryptedForm != nil, hasPendingEmail: hasPendingEmail, botName: botName, botAvatar: botAvatar)
        }
        let (fieldValues, canAuthorize, firstInvalidId, map) = buildRequestFields(form: form)
        requestMap = map
        let handle = "@\(botPeer.addressName ?? "")"
        let policyText = encryptedForm?.termsUrl != nil ? L.secureId.acceptPolicy(handle) : L.secureId.acceptHelp(handle, handle)
        return PassportLoomLibrary.mainRecord(mode: "request", isRequest: true, hasPendingEmail: hasPendingEmail, botName: botPeer.displayTitle, botAvatar: LoomPeerAvatars.name(botPeer.id), policyText: policyText, termsUrl: encryptedForm?.termsUrl ?? "", canAuthorize: canAuthorize, firstInvalidId: firstInvalidId, fields: fieldValues)
    }

    private func buildRequestFields(form: SecureIdForm) -> ([Value], Bool, String, [String: PassportFieldRequest]) {
        let requestedFields: [SecureIdRequestedFormField] = form.requestedFields.map { value in
            if case let .just(key) = value {
                switch key {
                case .email, .phone, .personalDetails, .address:
                    return value
                default:
                    return .oneOf([key])
                }
            }
            return value
        }
        let idCount = requestedFields.filter { $0.isIdentityField }.count
        let adCount = requestedFields.filter { $0.isAddressField }.count
        let isDetailsIndepend = idCount > 1 || idCount == 0
        let isAddressIndepend = adCount > 1 || adCount == 0
        let hasAddress = requestedFields.filter {
            if case .just(.address) = $0 { return true }
            return false
        }.count == 1
        let hasDetails = requestedFields.filter {
            if case .just(.personalDetails) = $0 { return true }
            return false
        }.count == 1
        var hasNativeName = requestedFields.filter {
            if case let .just(.personalDetails(nativeName)) = $0 { return nativeName }
            return false
        }.count == 1
        if hasNativeName, let details = searchValue(.personalDetails)?.personalDetails {
            if configuration?.nativeLanguageByCountry[details.residenceCountryCode] == "en" {
                hasNativeName = false
            }
        }

        var out: [Value] = []
        var map: [String: PassportFieldRequest] = [:]
        var filledCount = 0
        var firstInvalidId = ""

        func addField(title: String, desc: String, filled: Bool, isError: Bool, req: PassportFieldRequest) {
            let rowId = "req_\(out.count)"
            map[rowId] = req
            if (!filled || isError), firstInvalidId.isEmpty {
                firstInvalidId = rowId
            }
            out.append(.record([
                "id": .string(rowId),
                "title": .string(title),
                "desc": .string(desc),
                "filled": .bool(filled),
                "isError": .bool(isError),
            ]))
        }

        for field in requestedFields {
            switch field {
            case let .just(f):
                switch f {
                case .address:
                    if isAddressIndepend {
                        let fieldErrors = errors[.address] ?? [:]
                        if let value = searchValue(f.valueKey), case let .address(address) = value {
                            let errorText = fieldErrors[""] ?? fieldErrors.values.first ?? ""
                            let desc = errorText.isEmpty ? [address.street1, address.city, address.state, passportCountryManager.item(bySmallCountryName: address.countryCode)?.shortName ?? address.countryCode].filter { !$0.isEmpty }.joined(separator: ", ") : errorText
                            addField(title: L.secureId.requestPermissionResidentialAddress, desc: desc, filled: true, isError: !errorText.isEmpty, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: value, relativeValue: nil))
                            filledCount += 1
                        } else {
                            addField(title: L.secureId.requestPermissionResidentialAddress, desc: f.emptyDescription, filled: false, isError: emptyErrors, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: nil, relativeValue: nil))
                        }
                    }
                case .personalDetails:
                    if isDetailsIndepend {
                        let fieldErrors = errors[.personalDetails] ?? [:]
                        let errorText = fieldErrors[""] ?? fieldErrors.values.first ?? ""
                        if let value = searchValue(f.valueKey), case let .personalDetails(details) = value, (!hasNativeName || details.nativeName != nil) {
                            let desc = errorText.isEmpty ? [details.latinName.firstName + " " + details.latinName.lastName, details.gender.stringValue, details.birthdate.stringValue, passportCountryManager.item(bySmallCountryName: details.countryCode)?.shortName ?? details.countryCode].filter { !$0.isEmpty }.joined(separator: ", ") : errorText
                            addField(title: L.secureId.requestPermissionPersonalDetails, desc: desc, filled: true, isError: !errorText.isEmpty, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: value, relativeValue: nil))
                            filledCount += 1
                        } else {
                            addField(title: L.secureId.requestPermissionPersonalDetails, desc: f.emptyDescription, filled: false, isError: emptyErrors, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: nil, relativeValue: nil))
                        }
                    }
                case .email:
                    if let value = searchValue(f.valueKey), case let .email(email) = value {
                        addField(title: f.rawValue, desc: email.email, filled: true, isError: false, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: value, relativeValue: nil))
                        filledCount += 1
                    } else {
                        addField(title: f.rawValue, desc: f.emptyDescription, filled: false, isError: emptyErrors, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: nil, relativeValue: nil))
                    }
                case .phone:
                    if let value = searchValue(f.valueKey), case let .phone(phone) = value {
                        addField(title: f.rawValue, desc: formatPhoneNumber(phone.phone), filled: true, isError: false, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: value, relativeValue: nil))
                        filledCount += 1
                    } else {
                        addField(title: f.rawValue, desc: f.emptyDescription, filled: false, isError: emptyErrors, req: PassportFieldRequest(primary: f, secondary: nil, fillPrimary: true, relative: [], value: nil, relativeValue: nil))
                    }
                default:
                    break
                }
            case let .oneOf(fields):
                guard !fields.isEmpty else { continue }
                var descText: String
                if fields.count == 1 {
                    descText = L.secureId.uploadScanSingle(fields[0].rawValue.lowercased())
                } else {
                    let all = fields.prefix(fields.count - 1).map { $0.rawValue.lowercased() }.joined(separator: ", ")
                    descText = L.secureId.uploadScanMulti(all, fields[fields.count - 1].rawValue.lowercased())
                }
                switch fields[0] {
                case .bankStatement, .rentalAgreement, .utilityBill, .passportRegistration, .temporaryRegistration:
                    let secondary = fields.compactMap { searchValue($0.valueKey) }.first
                    let address = hasAddress ? searchValue(.address) : nil
                    let title: String = fields.count == 1 ? fields[0].rawValue : (fields.count == 2 ? L.secureId.requestTwoDocumentsTitle(fields[0].rawValue, fields[1].rawValue) : L.secureId.requestPermissionResidentialAddress)
                    if let docs = secondary?.verificationDocuments {
                        descText = L.secureId.addressScans(docs.count)
                    }
                    if let value = address, case let .address(addr) = value, hasAddress && !isAddressIndepend {
                        let addrText = [addr.street1, addr.city, addr.state, passportCountryManager.item(bySmallCountryName: addr.countryCode)?.shortName ?? addr.countryCode].filter { !$0.isEmpty }.joined(separator: ", ")
                        descText = addrText
                    }
                    if fields.count > 1, let secondary {
                        descText = secondary.requestFieldType.rawValue + ", " + descText
                    }
                    var isUnfilled = false
                    if let secondary, let matched = fields.first(where: { secondary.requestFieldType.valueKey == $0.valueKey }) {
                        if matched.hasTranslation && (secondary.translations?.isEmpty ?? true) {
                            isUnfilled = true
                            descText = L.secureId.requestUploadTranslation
                        }
                    }
                    let relative: [SecureIdRequestedFormFieldValue] = secondary.flatMap { s in fields.first(where: { s.requestFieldType.valueKey == $0.valueKey }).map { [$0] } } ?? fields
                    var mergedErrors: [String: String] = [:]
                    if hasAddress && !isAddressIndepend {
                        for (k, v) in errors[.address] ?? [:] { mergedErrors[k] = v }
                    }
                    for f in fields {
                        for (k, v) in errors[f.valueKey] ?? [:] { mergedErrors[k] = v }
                    }
                    let errorText = mergedErrors[""] ?? mergedErrors.values.first ?? ""
                    if !errorText.isEmpty { descText = errorText }
                    let addressField = requestedFields.first(where: { $0.valueKey == .address })?.fieldValue ?? .address
                    let req = PassportFieldRequest(primary: addressField, secondary: relative[0], fillPrimary: hasAddress && !isAddressIndepend, relative: relative, value: address, relativeValue: secondary)
                    if secondary != nil, (!hasAddress || isAddressIndepend || address != nil), !isUnfilled {
                        addField(title: title, desc: descText, filled: true, isError: !errorText.isEmpty, req: req)
                        if errorText.isEmpty { filledCount += 1 }
                    } else {
                        addField(title: title, desc: descText, filled: false, isError: emptyErrors, req: req)
                    }
                case .passport, .idCard, .driversLicense, .internalPassport:
                    let secondary = fields.compactMap { searchValue($0.valueKey) }.first
                    let details = hasDetails ? searchValue(.personalDetails) : nil
                    let title: String = fields.count == 1 ? fields[0].rawValue : (fields.count == 2 ? L.secureId.requestTwoDocumentsTitle(fields[0].rawValue, fields[1].rawValue) : L.secureId.requestPermissionIdentityDocument)
                    if let secondary {
                        descText = secondary.identifier ?? ""
                    }
                    if let value = details, case let .personalDetails(d) = value, hasDetails && !isDetailsIndepend {
                        let detailText = [d.latinName.firstName + " " + d.latinName.lastName, d.gender.stringValue, d.birthdate.stringValue, passportCountryManager.item(bySmallCountryName: d.countryCode)?.shortName ?? d.countryCode].filter { !$0.isEmpty }.joined(separator: ", ")
                        descText = (secondary != nil ? descText + ", " : "") + detailText
                    }
                    if fields.count > 1, let secondary {
                        descText = secondary.requestFieldType.rawValue + ", " + descText
                    }
                    var isUnfilled = false
                    if let secondary, let matched = fields.first(where: { secondary.requestFieldType.valueKey == $0.valueKey }) {
                        if matched.hasSelfie && secondary.selfieVerificationDocument == nil {
                            isUnfilled = true
                            descText = L.secureId.requestUploadSelfie
                        }
                        if matched.hasTranslation && (secondary.translations?.isEmpty ?? true) {
                            isUnfilled = true
                            descText = L.secureId.requestUploadTranslation
                        }
                    }
                    let relative: [SecureIdRequestedFormFieldValue] = secondary.flatMap { s in fields.first(where: { s.requestFieldType.valueKey == $0.valueKey }).map { [$0] } } ?? fields
                    var mergedErrors: [String: String] = [:]
                    if hasDetails && !isDetailsIndepend {
                        for (k, v) in errors[.personalDetails] ?? [:] { mergedErrors[k] = v }
                    }
                    for f in fields {
                        for (k, v) in errors[f.valueKey] ?? [:] { mergedErrors[k] = v }
                    }
                    let errorText = mergedErrors[""] ?? mergedErrors.values.first ?? ""
                    if !errorText.isEmpty { descText = errorText }
                    let personalField = requestedFields.first(where: { $0.valueKey == .personalDetails })?.fieldValue ?? .personalDetails(nativeName: true)
                    let req = PassportFieldRequest(primary: personalField, secondary: relative[0], fillPrimary: hasDetails && !isDetailsIndepend, relative: relative, value: details, relativeValue: secondary)
                    if secondary != nil, (!hasDetails || isDetailsIndepend || details != nil), !isUnfilled, (!hasNativeName || details?.personalDetails?.nativeName != nil) {
                        addField(title: title, desc: descText, filled: true, isError: !errorText.isEmpty, req: req)
                        if errorText.isEmpty { filledCount += 1 }
                    } else {
                        addField(title: title, desc: descText, filled: false, isError: emptyErrors, req: req)
                    }
                default:
                    break
                }
            }
        }
        let targetCount = requestedFields.count - (hasDetails && !isDetailsIndepend ? 1 : 0) - (hasAddress && !isAddressIndepend ? 1 : 0)
        return (out, filledCount == targetCount, firstInvalidId, map)
    }

    private func buildEmailRecord() -> Value {
        let savedEmail = searchValue(.email)?.emailValue?.email ?? ""
        let defaultEmail = passwordSettings?.email ?? ""
        return .record([
            "ready": .bool(true),
            "defaultEmail": .string(defaultEmail),
            "savedEmail": .string(savedEmail),
            "pendingEmail": .string(pendingEmailVerify?.email ?? ""),
            "codeLength": .int(Int(pendingEmailVerify?.length ?? 0)),
        ])
    }

    private func buildPhoneRecord() -> Value {
        let defaultPhone = (peer as? TelegramUser)?.phone ?? ""
        let defaultFormatted = defaultPhone.isEmpty ? "" : formatPhoneNumber(defaultPhone)
        let base: [String: Value] = [
            "ready": .bool(true),
            "defaultPhone": .string(defaultPhone),
            "defaultPhoneFormatted": .string(defaultFormatted),
            "separatorHeight": .double(Double(CGFloat.borderSize)),
        ]
        return .record(base.merging(phoneFields.stateValues()) { $1 })
    }

    private func documentRecord(_ doc: SecureIdVerificationDocument, header: String, errorText: String?) -> Value {
        let id = passportDocId(doc)
        let status: String
        let isError: Bool
        let uploading: Bool
        let progress: Double
        switch doc {
        case let .remote(file):
            if let errorText, !errorText.isEmpty {
                status = errorText
                isError = true
            } else {
                status = timestampFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(file.timestamp)))
                isError = false
            }
            uploading = false
            progress = 1
        case let .local(local):
            switch local.state {
            case .uploaded:
                status = timestampFormatter.string(from: Date())
                isError = false
                uploading = false
                progress = 1
            case let .uploading(p):
                status = L.secureId.fileUploadProgress("\(Int(p * 100.0))%")
                isError = false
                uploading = true
                progress = Double(p)
            }
        }
        return .record([
            "id": .string(id),
            "thumb": .string(LoomMediaImages.name("passport_\(id)")),
            "header": .string(header),
            "status": .string(status),
            "isError": .bool(isError),
            "uploading": .bool(uploading),
            "progress": .double(progress),
        ])
    }

    private func buildAddressRecord() -> Value {
        guard let active = activeAddress else {
            return .record(["ready": .bool(false)])
        }
        let address = active.hasMainField ? searchValue(.address)?.addressValue : nil
        let relativeValue = active.relative.flatMap { searchValue($0.valueKey) }
        let aErrors = errors[.address] ?? [:]
        let rErrors = active.relative.flatMap { errors[$0.valueKey] } ?? [:]
        var mergedErrors: [String: Value] = [:]
        for (k, v) in aErrors { mergedErrors[k] = .string(v) }
        if let scanErr = rErrors["scan"] { mergedErrors["scan"] = .string(scanErr) }
        if let trErr = rErrors["translation"] { mergedErrors["translation"] = .string(trErr) }

        let fileDocs = active.relative.flatMap { files[$0.valueKey] } ?? []
        let transDocs = active.relative.flatMap { translations[$0.valueKey] } ?? []
        let fileRecords = fileDocs.enumerated().map { idx, doc in
            documentRecord(doc, header: L.secureId.scanNumber(idx + 1), errorText: rErrors[passportDocErrorKey(doc)])
        }
        let transRecords = transDocs.enumerated().map { idx, doc in
            documentRecord(doc, header: L.secureId.scanNumber(idx + 1), errorText: rErrors[passportDocErrorKey(doc)])
        }
        let countryCode = address?.countryCode ?? ""
        let countryName = countryCode.isEmpty ? "" : passportCountryName(for: countryCode, countries: countries)
        let canDelete = address != nil || relativeValue != nil
        return .record([
            "ready": .bool(true),
            "hasMainField": .bool(active.hasMainField),
            "hasRelative": .bool(active.relative != nil),
            "hasTranslation": .bool(active.relative?.hasTranslation ?? false),
            "canDelete": .bool(canDelete),
            "deleteTitle": .string(relativeValue != nil ? L.secureId.deleteIdentity : L.secureId.deleteAddress),
            "deleteConfirm": .string(active.relative == nil ? L.secureId.confirmDeleteAddress : L.secureId.confirmDeleteDocument),
            "deleteOption": .string(active.hasMainField ? L.secureId.confirmDeleteAddress : ""),
            "street1": .string(address?.street1 ?? ""),
            "street2": .string(address?.street2 ?? ""),
            "city": .string(address?.city ?? ""),
            "region": .string(address?.state ?? ""),
            "countryCode": .string(countryCode),
            "countryName": .string(countryName),
            "postcode": .string(address?.postcode ?? ""),
            "errors": .record(mergedErrors),
            "files": .list(fileRecords),
            "translations": .list(transRecords),
            "canAddFile": .bool(fileDocs.count < passportScansLimit),
            "canAddTranslation": .bool(transDocs.count < passportScansLimit),
        ])
    }

    private func buildIdentityRecord() -> Value {
        guard let active = activeIdentity else {
            return .record(["ready": .bool(false)])
        }
        let details = active.primary != nil ? searchValue(.personalDetails)?.personalDetails : nil
        let relativeValue = active.relative.flatMap { searchValue($0.valueKey) }
        let pdErrors = errors[.personalDetails] ?? [:]
        let rErrors = active.relative.flatMap { errors[$0.valueKey] } ?? [:]
        var mergedErrors: [String: Value] = [:]
        for (k, v) in pdErrors { mergedErrors[k] = .string(v) }
        for (k, v) in rErrors where ["identifier", "expiryDate", "scan", "translation"].contains(k) {
            mergedErrors[k] = .string(v)
        }

        let draft = active.mrzDraft ?? PassportIdentityDraft(
            firstName: details?.latinName.firstName ?? "",
            middleName: details?.latinName.middleName ?? "",
            lastName: details?.latinName.lastName ?? "",
            firstNameNative: details?.nativeName?.firstName ?? "",
            middleNameNative: details?.nativeName?.middleName ?? "",
            lastNameNative: details?.nativeName?.lastName ?? "",
            gender: details.map { $0.gender == .female ? "female" : "male" } ?? "",
            birthDay: details.map { String($0.birthdate.day) } ?? "",
            birthMonth: details.map { String($0.birthdate.month) } ?? "",
            birthYear: details.map { String($0.birthdate.year) } ?? "",
            citizenship: details?.countryCode ?? "",
            residence: details?.residenceCountryCode ?? "",
            identifier: relativeValue?.identifier ?? "",
            expiryDay: relativeValue?.expiryDate.map { String($0.day) } ?? "",
            expiryMonth: relativeValue?.expiryDate.map { String($0.month) } ?? "",
            expiryYear: relativeValue?.expiryDate.map { String($0.year) } ?? ""
        )

        let effectiveResidence = active.residenceOverride ?? draft.residence
        var showNativeName = false
        var nativeTitle = L.secureId.nameNativeHeaderEmpty
        var nativeDesc = ""
        if let primary = active.primary, case let .personalDetails(nativeName) = primary, nativeName, !effectiveResidence.isEmpty {
            if configuration?.nativeLanguageByCountry[effectiveResidence] != "en" {
                showNativeName = true
                let countryTitle = passportCountryName(for: effectiveResidence, countries: countries)
                if let lang = configuration?.nativeLanguageByCountry[effectiveResidence] {
                    let key = "Passport.Language.\(lang)"
                    let localized = localizedString(key)
                    if localized == key {
                        nativeDesc = L.secureId.nameNativeDescLanguage(countryTitle)
                    } else {
                        nativeTitle = L.secureId.nameNativeHeader(localized.uppercased())
                        nativeDesc = L.secureId.nameNativeDescEmpty
                    }
                } else {
                    nativeDesc = L.secureId.nameNativeDescLanguage(countryTitle)
                }
            }
        }

        var idTitle = ""
        var idPlaceholder = ""
        var frontUploadIcon = "icon.passportPassport"
        if let rel = active.relative {
            switch rel {
            case .passport, .internalPassport:
                idTitle = L.secureId.identityPassportPlaceholder
                idPlaceholder = L.secureId.identityPassportInputPlaceholder
                frontUploadIcon = "icon.passportPassport"
            case .idCard:
                idTitle = L.secureId.identityCardIdPlaceholder
                idPlaceholder = L.secureId.identityCardIdInputPlaceholder
                frontUploadIcon = "icon.passportIdCard"
            case .driversLicense:
                idTitle = L.secureId.identityLicensePlaceholder
                idPlaceholder = L.secureId.identityLicenseInputPlaceholder
                frontUploadIcon = "icon.passportDriverLicense"
            default:
                break
            }
        }

        let isMainNotFront = !(active.relative?.hasBacksideDocument ?? false)
        let frontDoc = active.relative.flatMap { frontSideFile[$0.valueKey] }.map {
            documentRecord($0, header: isMainNotFront ? L.secureId.uploadTitleMainPage : L.secureId.uploadTitleFrontSide, errorText: rErrors["front_side"])
        }
        let backDoc = active.relative.flatMap { backSideFile[$0.valueKey] }.map {
            documentRecord($0, header: L.secureId.uploadTitleReverseSide, errorText: rErrors["reverse_side"])
        }
        let selfieDoc = active.relative.flatMap { selfies[$0.valueKey] }.map {
            documentRecord($0, header: L.secureId.identitySelfie, errorText: rErrors["selfie"])
        }
        let transDocs = active.relative.flatMap { translations[$0.valueKey] } ?? []
        let transRecords = transDocs.enumerated().map { idx, doc in
            documentRecord(doc, header: L.secureId.scanNumber(idx + 1), errorText: rErrors[passportDocErrorKey(doc)])
        }

        let genderLabel: String = draft.gender == "male" ? L.secureId.genderMale : (draft.gender == "female" ? L.secureId.genderFemale : "")
        let canDelete = details != nil || relativeValue != nil
        let deleteConfirm: String
        if active.primary != nil && active.relative != nil {
            deleteConfirm = L.secureId.confirmDeleteDocument
        } else if active.primary != nil {
            deleteConfirm = L.secureId.deleteConfirmPersonalDetails
        } else {
            deleteConfirm = L.secureId.confirmDeleteDocument
        }

        return .record([
            "ready": .bool(true),
            "mrzVersion": .int(active.mrzVersion),
            "hasPrimary": .bool(active.primary != nil),
            "hasRelative": .bool(active.relative != nil),
            "hasBackside": .bool(active.relative?.hasBacksideDocument ?? false),
            "hasSelfie": .bool(active.relative?.hasSelfie ?? false),
            "hasTranslation": .bool(active.relative?.hasTranslation ?? false),
            "isMainNotFront": .bool(isMainNotFront),
            "idTitle": .string(idTitle),
            "idPlaceholder": .string(idPlaceholder),
            "frontUploadDesc": .string(active.relative?.uploadFrontTitleText ?? ""),
            "backUploadDesc": .string(active.relative?.uploadBackTitleText ?? ""),
            "frontUploadIcon": .string(frontUploadIcon),
            "showNativeName": .bool(showNativeName),
            "nativeTitle": .string(nativeTitle),
            "nativeDesc": .string(nativeDesc),
            "canDelete": .bool(canDelete),
            "deleteTitle": .string(relativeValue != nil ? L.secureId.deleteIdentity : L.secureId.deletePersonalDetails),
            "deleteConfirm": .string(deleteConfirm),
            "deleteOption": .string(active.primary != nil && active.relative != nil ? L.secureId.deletePersonalDetails : ""),
            "firstName": .string(draft.firstName),
            "middleName": .string(draft.middleName),
            "lastName": .string(draft.lastName),
            "firstNameNative": .string(draft.firstNameNative),
            "middleNameNative": .string(draft.middleNameNative),
            "lastNameNative": .string(draft.lastNameNative),
            "gender": .string(draft.gender),
            "genderLabel": .string(genderLabel),
            "birthDay": .string(draft.birthDay),
            "birthMonth": .string(draft.birthMonth),
            "birthYear": .string(draft.birthYear),
            "citizenship": .string(draft.citizenship),
            "citizenshipName": .string(draft.citizenship.isEmpty ? "" : passportCountryName(for: draft.citizenship, countries: countries)),
            "residence": .string(effectiveResidence),
            "residenceName": .string(effectiveResidence.isEmpty ? "" : passportCountryName(for: effectiveResidence, countries: countries)),
            "identifier": .string(draft.identifier),
            "expiryDay": .string(draft.expiryDay),
            "expiryMonth": .string(draft.expiryMonth),
            "expiryYear": .string(draft.expiryYear),
            "errors": .record(mergedErrors),
            "frontDoc": frontDoc ?? .null,
            "backDoc": backDoc ?? .null,
            "selfieDoc": selfieDoc ?? .null,
            "translations": .list(transRecords),
            "canAddTranslation": .bool(transDocs.count < passportScansLimit),
        ])
    }

    func verifyPassword(_ password: String, completion: @escaping (String) -> Void) {
        if let encryptedForm {
            let signal = context.engine.secureId.accessSecureId(password: password) |> map { data in
                (decryptedSecureIdForm(context: data.context, form: encryptedForm), data.context, data.settings)
            } |> deliverOnMainQueue
            checkPasswordDisposable.set(signal.start(next: { [weak self] form, ctx, settings in
                guard let self else { return }
                self.context.setTemporaryPwd(password)
                self.accessContext = ctx
                self.passwordSettings = settings
                self.verifyDocumentContext = self.makeVerifyDocumentContext(ctx)
                self.decryptedForm = form
                self.passwordError = nil
                self.tmpPwd = nil
                if let form {
                    self.errors = self.parseFormErrors(form)
                    self.applyUpdatedValues(form.values, replacing: true)
                } else {
                    self.applyUpdatedValues([], replacing: true)
                }
                self.notifyMain()
                completion("ok")
            }, error: { [weak self] error in
                guard let self else { return }
                switch error {
                case .secretPasswordMismatch:
                    completion("secretMismatch")
                case let .passwordError(err):
                    if case .limitExceeded = err {
                        self.passwordError = L.secureId.passwordErrorLimit
                    } else {
                        self.passwordError = L.secureId.passwordErrorInvalid
                    }
                    self.notifyMain()
                    completion("invalid")
                case .generic:
                    completion("generic")
                }
            }))
        } else {
            let signal = context.engine.secureId.accessSecureId(password: password) |> mapToSignal { [weak self] data -> Signal<([SecureIdValueWithContext], SecureIdAccessContext, TwoStepVerificationSettings), SecureIdAccessError> in
                guard let self else { return .complete() }
                return getAllSecureIdValues(network: self.context.account.network)
                    |> map { decryptedAllSecureIdValues(context: data.context, encryptedValues: $0) }
                    |> mapError { _ in SecureIdAccessError.generic }
                    |> map { ($0, data.context, data.settings) }
            } |> deliverOnMainQueue
            checkPasswordDisposable.set(signal.start(next: { [weak self] values, ctx, settings in
                guard let self else { return }
                self.context.setTemporaryPwd(password)
                self.accessContext = ctx
                self.passwordSettings = settings
                self.verifyDocumentContext = self.makeVerifyDocumentContext(ctx)
                self.isSettingsView = true
                self.passwordError = nil
                self.tmpPwd = nil
                self.applyUpdatedValues(values, replacing: true)
                self.notifyMain()
                completion("ok")
            }, error: { error in
                switch error {
                case .secretPasswordMismatch:
                    completion("secretMismatch")
                case .passwordError:
                    completion("invalid")
                case .generic:
                    completion("generic")
                }
            }))
        }
    }

    func resetSecretMismatch(password: String, window: Window) {
        _ = showModalProgress(signal: context.engine.auth.updateTwoStepVerificationPassword(currentPassword: password, updatedPassword: .none) |> deliverOnMainQueue, for: window).start(next: { [weak self] _ in
            guard let self else { return }
            self.passwordResult = nil
            self.passwordData = .notSet(pendingEmail: nil)
            self.passwordError = nil
            self.notifyMain()
        })
    }

    func confirmEmailCode(_ code: String, window: Window, completion: @escaping (String) -> Void) {
        emailCodeError = nil
        emailActivationDisposable.set(showModalProgress(signal: context.engine.auth.confirmTwoStepRecoveryEmail(code: code) |> deliverOnMainQueue, for: window).start(error: { [weak self] error in
            guard let self else { return }
            let text: String
            switch error {
            case .invalidEmail: text = L.twoStepAuth.emailInvalid
            case .invalidCode: text = L.twoStepAuth.emailCodeInvalid
            case .expired: text = L.twoStepAuth.emailCodeExpired
            case .flood: text = L.twoStepAuth.floodError
            case .generic: text = L.unscoped.unknownError
            }
            self.emailCodeError = text
            self.notifyMain()
            completion(text)
        }, completed: { [weak self] in
            guard let self else { return }
            let savedPwd: String?
            if case let .password(p, _)? = self.passwordResult { savedPwd = p } else { savedPwd = nil }
            self.passwordConfigDisposable.set(showModalProgress(signal: self.context.engine.auth.twoStepVerificationConfiguration() |> deliverOnMainQueue, for: window).start(next: { [weak self] config in
                guard let self else { return }
                self.passwordData = config
                if case .set = config, let pwd = savedPwd {
                    self.verifyPassword(pwd, completion: { _ in completion("") })
                } else {
                    self.notifyMain()
                    completion("")
                }
            }))
        }))
    }

    func abortVerification(window: Window) {
        emailActivationDisposable.set(nil)
        passwordConfigDisposable.set(showModalProgress(signal: context.engine.auth.updateTwoStepVerificationPassword(currentPassword: nil, updatedPassword: .none) |> `catch` { _ -> Signal<UpdateTwoStepVerificationPasswordResult, NoError> in .complete() } |> deliverOnMainQueue, for: window).start(next: { [weak self] _ in
            guard let self else { return }
            self.passwordSettings = nil
            self.passwordData = .notSet(pendingEmail: nil)
            self.notifyMain()
        }))
    }

    func createPassword(password: String, hint: String, email: String?) {
        passwordResult = .password(password: password, pendingEmail: nil)
        passwordData = nil
        notifyMain()
        passwordConfigDisposable.set((context.engine.auth.updateTwoStepVerificationPassword(currentPassword: nil, updatedPassword: .password(password: password, hint: hint, email: email)) |> `catch` { _ -> Signal<UpdateTwoStepVerificationPasswordResult, NoError> in .complete() } |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            switch result {
            case let .password(pwd, pendingEmail):
                self.tmpPwd = pwd
                if let email {
                    self.passwordData = .notSet(pendingEmail: TwoStepVerificationPendingEmail(pattern: email, codeLength: pendingEmail?.codeLength))
                    self.notifyMain()
                } else {
                    self.passwordData = .set(hint: hint, hasRecoveryEmail: false, pendingEmail: pendingEmail, hasSecureValues: false, pendingResetTimestamp: nil)
                    self.notifyMain()
                    self.verifyPassword(pwd, completion: { _ in })
                }
            case .none:
                self.passwordData = .notSet(pendingEmail: nil)
                self.notifyMain()
            }
        }))
    }

    func requestRecoveryCode(from call: LoomCall, window: Window, completion: @escaping (Bool) -> Void) {
        recoverDisposable.set(showModalProgress(signal: context.engine.auth.requestTwoStepVerificationPasswordRecoveryCode() |> deliverOnMainQueue, for: window).start(next: { [weak self] pattern in
            guard let self else { return }
            self.pushScreen("passport.recover_password", from: call, state: ["pattern": .string(pattern)])
            completion(true)
        }, error: { _ in
            completion(false)
        }))
    }

    func recoverPassword(code: String, window: Window, completion: @escaping (Bool) -> Void) {
        recoverDisposable.set(showModalProgress(signal: context.engine.auth.checkPasswordRecoveryCode(code: code) |> deliverOnMainQueue, for: window).start(error: { _ in
            completion(false)
        }, completed: { [weak self] in
            guard let self else { return }
            self.passwordResult = nil
            self.passwordSettings = nil
            self.passwordData = .notSet(pendingEmail: nil)
            self.notifyMain()
            completion(true)
        }))
    }

    private func renewPhoneFields() {
        let fields = AuthPhoneFields()
        fields.onChange = { [weak self] in
            self?.notifyPhone()
        }
        if !phoneCountries.isEmpty {
            fields.setCountries(phoneCountries)
        }
        phoneFields = fields
    }

    func pushScreen(_ id: String, from call: LoomCall, title: String? = nil, state: [String: Value] = [:]) {
        guard let view = call.origin as? NSView,
              let screen = LoomScreenController.owner(of: view),
              let nav = screen.navigationController,
              let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let screenEnvironment: LoomUIEnvironment
        if id == "passport.phone" {
            renewPhoneFields()
            screenEnvironment = AuthPhoneFieldLoomControl.environment(environment, fields: phoneFields)
        } else {
            screenEnvironment = environment
        }
        guard let next = LoomScreens.make(.bundled(id: id, bundle: .module), environment: screenEnvironment, account: context, title: title, state: state, libraries: makeLibraries(), images: avatars) else { return }
        nav.push(next)
    }

    func openField(id: String, from call: LoomCall, window: Window) {
        if isSettingsView {
            switch id {
            case "personalDetails":
                let keys: [SecureIdValueKey] = [.personalDetails, .idCard, .passport, .driversLicense, .internalPassport]
                let rel = keys.map(\.requestFieldType)
                let selectorValues = rel.map { field in
                    ValuesSelectorValue<SecureIdRequestedFormFieldValue>(localized: values.contains(where: { $0.value.key == field.valueKey }) ? field.descEdit : field.descAdd, value: field)
                }
                if let modal = ValuesSelectorModalController(values: selectorValues, selected: selectorValues[0], title: L.secureId.identityDocument, onComplete: { [weak self] selected in
                    guard let self else { return }
                    let isPersonal = selected.value.valueKey == .personalDetails
                    self.openIdentity(field: selected.value, primary: isPersonal ? .personalDetails(nativeName: true) : nil, relative: isPersonal ? nil : selected.value, isSettingsEdit: true, from: call)
                }) { showModal(with: modal, for: window) }
            case "address":
                let keys: [SecureIdValueKey] = [.address, .rentalAgreement, .utilityBill, .bankStatement, .passportRegistration, .temporaryRegistration]
                let rel = keys.map(\.requestFieldType)
                let selectorValues = rel.map { field in
                    ValuesSelectorValue<SecureIdRequestedFormFieldValue>(localized: values.contains(where: { $0.value.key == field.valueKey }) ? field.descEdit : field.descAdd, value: field)
                }
                if let modal = ValuesSelectorModalController(values: selectorValues, selected: selectorValues[0], title: L.secureId.residentialAddress, onComplete: { [weak self] selected in
                    guard let self else { return }
                    let isAddr = selected.value == .address
                    self.openAddress(field: selected.value, relative: isAddr ? nil : selected.value, hasMainField: isAddr, isSettingsEdit: true, from: call)
                }) { showModal(with: modal, for: window) }
            case "email":
                openEmailField(existingKey: searchValue(.email)?.key, from: call, window: window)
            case "phone":
                openPhoneField(existingKey: searchValue(.phone)?.key, from: call, window: window)
            default:
                break
            }
            return
        }

        guard let req = requestMap[id] else { return }
        switch req.primary {
        case .address:
            if req.relative.count > 1 {
                let selectorValues = req.relative.map { ValuesSelectorValue(localized: $0.rawValue, value: $0) }
                if let modal = ValuesSelectorModalController(values: selectorValues, selected: selectorValues[0], title: L.secureId.residentialAddress, onComplete: { [weak self] selected in
                    guard let self else { return }
                    filePanel(with: photoExts, for: window, completion: { [weak self] paths in
                        guard let self, let paths else { return }
                        self.openAddress(field: req.primary, relative: selected.value, hasMainField: req.fillPrimary, isSettingsEdit: false, from: call)
                        self.appendLocalFiles(paths, for: selected.value.valueKey, isTranslation: false, window: window)
                    })
                }) { showModal(with: modal, for: window) }
            } else {
                openAddress(field: req.primary, relative: req.relative.first, hasMainField: req.fillPrimary, isSettingsEdit: false, from: call)
            }
        case .personalDetails:
            if req.relative.count > 1 {
                let selectorValues = req.relative.map { ValuesSelectorValue(localized: $0.rawValue, value: $0) }
                if let modal = ValuesSelectorModalController(values: selectorValues, selected: selectorValues[0], title: L.secureId.identityDocument, onComplete: { [weak self] selected in
                    guard let self else { return }
                    if req.relativeValue?.frontSideVerificationDocument != nil {
                        self.openIdentity(field: req.primary, primary: req.fillPrimary ? req.primary : nil, relative: selected.value, isSettingsEdit: false, from: call)
                    } else {
                        filePanel(with: photoExts, allowMultiple: false, for: window, completion: { [weak self] paths in
                            guard let self, let file = paths?.first else { return }
                            self.openIdentity(field: req.primary, primary: req.fillPrimary ? req.primary : nil, relative: selected.value, isSettingsEdit: false, from: call)
                            self.importFrontMrz(file: file, relative: selected.value)
                        })
                    }
                }) { showModal(with: modal, for: window) }
            } else if let only = req.relative.first {
                if req.relativeValue?.frontSideVerificationDocument != nil {
                    openIdentity(field: req.primary, primary: req.fillPrimary ? req.primary : nil, relative: only, isSettingsEdit: false, from: call)
                } else {
                    filePanel(with: photoExts, allowMultiple: false, for: window, completion: { [weak self] paths in
                        guard let self, let file = paths?.first else { return }
                        self.openIdentity(field: req.primary, primary: req.fillPrimary ? req.primary : nil, relative: only, isSettingsEdit: false, from: call)
                        self.importFrontMrz(file: file, relative: only)
                    })
                }
            } else {
                openIdentity(field: req.primary, primary: req.fillPrimary ? req.primary : nil, relative: nil, isSettingsEdit: false, from: call)
            }
        case .email:
            openEmailField(existingKey: req.value?.key, from: call, window: window)
        case .phone:
            openPhoneField(existingKey: req.value?.key, from: call, window: window)
        default:
            break
        }
    }

    private func openEmailField(existingKey: SecureIdValueKey?, from call: LoomCall, window: Window) {
        if let key = existingKey {
            verifyAlert_button(for: window, information: L.secureId.removeEmail, successHandler: { [weak self] _ in
                self?.deleteSingleValue(key, window: window)
            })
        } else {
            pendingEmailVerify = nil
            pushScreen("passport.email", from: call)
        }
    }

    private func openPhoneField(existingKey: SecureIdValueKey?, from call: LoomCall, window: Window) {
        if let key = existingKey {
            verifyAlert_button(for: window, information: L.secureId.removePhoneNumber, successHandler: { [weak self] _ in
                self?.deleteSingleValue(key, window: window)
            })
        } else {
            pendingPhoneVerify = nil
            pushScreen("passport.phone", from: call)
        }
    }

    private func openAddress(field: SecureIdRequestedFormFieldValue, relative: SecureIdRequestedFormFieldValue?, hasMainField: Bool, isSettingsEdit: Bool, from call: LoomCall) {
        let addr = hasMainField ? searchValue(.address)?.addressValue : nil
        let loaded = PassportAddressDraft(
            street1: addr?.street1 ?? "",
            street2: addr?.street2 ?? "",
            city: addr?.city ?? "",
            region: addr?.state ?? "",
            countryCode: addr?.countryCode ?? "",
            postcode: addr?.postcode ?? ""
        )
        activeAddress = ActiveAddressContext(field: field, relative: relative, hasMainField: hasMainField, isSettingsEdit: isSettingsEdit, loadedDraft: loaded)
        pushScreen("passport.address", from: call, title: relative?.rawValue ?? field.rawValue)
    }

    private func openIdentity(field: SecureIdRequestedFormFieldValue, primary: SecureIdRequestedFormFieldValue?, relative: SecureIdRequestedFormFieldValue?, isSettingsEdit: Bool, from call: LoomCall) {
        imageImports.reset()
        let details = primary != nil ? searchValue(.personalDetails)?.personalDetails : nil
        let relValue = relative.flatMap { searchValue($0.valueKey) }
        let loaded = PassportIdentityDraft(
            firstName: details?.latinName.firstName ?? "",
            middleName: details?.latinName.middleName ?? "",
            lastName: details?.latinName.lastName ?? "",
            firstNameNative: details?.nativeName?.firstName ?? "",
            middleNameNative: details?.nativeName?.middleName ?? "",
            lastNameNative: details?.nativeName?.lastName ?? "",
            gender: details.map { $0.gender == .female ? "female" : "male" } ?? "",
            birthDay: details.map { String($0.birthdate.day) } ?? "",
            birthMonth: details.map { String($0.birthdate.month) } ?? "",
            birthYear: details.map { String($0.birthdate.year) } ?? "",
            citizenship: details?.countryCode ?? "",
            residence: details?.residenceCountryCode ?? "",
            identifier: relValue?.identifier ?? "",
            expiryDay: relValue?.expiryDate.map { String($0.day) } ?? "",
            expiryMonth: relValue?.expiryDate.map { String($0.month) } ?? "",
            expiryYear: relValue?.expiryDate.map { String($0.year) } ?? ""
        )
        activeIdentity = ActiveIdentityContext(field: field, primary: primary, relative: relative, isSettingsEdit: isSettingsEdit, residenceOverride: nil, mrzDraft: nil, mrzVersion: 0, loadedDraft: loaded)
        pushScreen("passport.identity", from: call, title: relative?.rawValue ?? field.rawValue)
    }

    private func deleteSingleValue(_ key: SecureIdValueKey, window: Window) {
        saveDisposable.set(showModalProgress(signal: deleteSecureIdValues(network: context.account.network, keys: Set([key])) |> deliverOnMainQueue, for: window).start(completed: { [weak self] in
            guard let self else { return }
            self.applyRemovedValue(key)
            self.notifyAll()
        }))
    }

    func saveValues(_ toSave: [SecureIdValue], window: Window, completion: @escaping (Bool) -> Void) {
        guard let ctx = accessContext else {
            completion(false)
            return
        }
        let signal = combineLatest(toSave.map { value in
            saveSecureIdValue(postbox: context.account.postbox, network: context.account.network, context: ctx, value: value, uploadedFiles: [:])
        }) |> deliverOnMainQueue
        saveDisposable.set(showModalProgress(signal: signal, for: window).start(next: { [weak self] saved in
            guard let self else { return }
            self.applyUpdatedValues(saved, replacing: false)
            for item in saved {
                self.clearErrors(for: item.value.key)
            }
            self.emptyErrors = false
            self.notifyAll()
            completion(true)
        }, error: { error in
            alert(for: window, info: "\(error)")
            completion(false)
        }))
    }

    func deleteValues(_ keys: [SecureIdValueKey], window: Window, completion: @escaping (Bool) -> Void) {
        guard !keys.isEmpty else {
            completion(true)
            return
        }
        saveDisposable.set(showModalProgress(signal: deleteSecureIdValues(network: context.account.network, keys: Set(keys)) |> deliverOnMainQueue, for: window).start(error: { error in
            alert(for: window, info: "\(error)")
            completion(false)
        }, completed: { [weak self] in
            guard let self else { return }
            for key in keys { self.applyRemovedValue(key) }
            self.notifyAll()
            completion(true)
        }))
    }

    func authorize(window: Window, completion: @escaping (String) -> Void) {
        guard let inAppRequest = request, let encryptedForm else {
            completion("")
            return
        }
        let requestedFields: [SecureIdRequestedFormField] = encryptedForm.requestedFields.map { value in
            if case let .just(key) = value {
                switch key {
                case .email, .phone, .personalDetails, .address: return value
                default: return .oneOf([key])
                }
            }
            return value
        }
        var grantValues: [SecureIdValueWithContext] = []
        for field in requestedFields {
            switch field {
            case let .just(f):
                if let v = values.first(where: { $0.value.key == f.valueKey }) {
                    grantValues.append(v)
                }
            case let .oneOf(fields):
                if fields.count == 1 {
                    if let v = values.first(where: { $0.value.key == fields[0].valueKey }) {
                        grantValues.append(v)
                    }
                } else if let matched = fields.first(where: { searchValue($0.valueKey) != nil }),
                          let v = values.first(where: { $0.value.key == matched.valueKey }) {
                    grantValues.append(v)
                }
            }
        }
        let signal = grantSecureIdAccess(network: context.account.network, peerId: inAppRequest.peerId, publicKey: inAppRequest.publicKey, scope: inAppRequest.scope, opaquePayload: inAppRequest.isModern ? Data() : inAppRequest.nonce, opaqueNonce: inAppRequest.isModern ? inAppRequest.nonce : Data(), values: grantValues, requestedFields: encryptedForm.requestedFields) |> deliverOnMainQueue
        authorizeDisposable.set(showModalProgress(signal: signal, for: window).start(error: { error in
            completion("\(error)")
        }, completed: { [weak self] in
            guard let self else { return }
            self.authorized = true
            self.executeCallback(true)
            _ = window.closeInterceptor?()
            completion("")
        }))
    }

    func didCancel() {
        guard request != nil, !authorized, !cancelled else { return }
        cancelled = true
        executeCallback(false)
    }

    private func executeCallback(_ success: Bool) {
        guard let callback = request?.callback else { return }
        if callback.hasPrefix("tgbot") {
            let range = callback.nsstring.range(of: "://")
            if range.location != NSNotFound {
                let rawBotId = callback.nsstring.substring(with: NSMakeRange(5, range.location - 5))
                if let botId = Int32(rawBotId), "tgbot\(botId)://passport" == callback {
                    LinkHooks.shared.openExternalLink(callback + (success ? "/success" : "/cancel"), false)
                }
            }
        } else {
            LinkHooks.shared.openExternalLink(addUrlParameter(value: "tg_passport=\(success ? "success" : "cancel")", to: callback), false)
        }
    }

    private func appendLocalFiles(_ paths: [String], for key: SecureIdValueKey, isTranslation: Bool, window: Window) {
        let localFiles: [SecureIdVerificationDocument] = paths.map {
            .local(SecureIdVerificationLocalDocument(id: arc4random64(), resource: LocalFileReferenceMediaResource(localFilePath: $0, randomId: arc4random64()), state: .uploading(0)))
        }
        if isTranslation {
            var current = translations[key] ?? []
            if localFiles.count + current.count > passportScansLimit {
                alert(for: window, info: L.secureId.errorScansLimit)
            }
            current.append(contentsOf: localFiles)
            translations[key] = Array(current.prefix(passportScansLimit))
            errors[key]?.removeValue(forKey: "translation")
        } else {
            var current = files[key] ?? []
            if localFiles.count + current.count > passportScansLimit {
                alert(for: window, info: L.secureId.errorScansLimit)
            }
            current.append(contentsOf: localFiles)
            files[key] = Array(current.prefix(passportScansLimit))
            errors[key]?.removeValue(forKey: "scan")
        }
        syncDocumentContext()
        notifyAddress()
        notifyIdentity()
    }

    private func importFrontMrz(file: String, relative: SecureIdRequestedFormFieldValue) {
        imageImports.load(file: file, field: relative.valueKey, kind: .front) { [weak self] image in
            guard let self else { return }
            let recognized = passportMRZ(image)
            let mrz = TGPassportMRZ.parseLines(recognized?.components(separatedBy: "\n"))
            let localFile: SecureIdVerificationDocument = .local(SecureIdVerificationLocalDocument(id: arc4random64(), resource: LocalFileReferenceMediaResource(localFilePath: file, randomId: arc4random64()), state: .uploading(0)))
            if let mrz, relative.isEqualToMRZ(mrz) {
                self.applyMrzToIdentity(mrz: mrz, front: true)
            }
            self.frontSideFile[relative.valueKey] = localFile
            self.syncDocumentContext()
            self.notifyIdentity()
        }
    }

    private func importBackMrz(file: String, relative: SecureIdRequestedFormFieldValue) {
        imageImports.load(file: file, field: relative.valueKey, kind: .back) { [weak self] image in
            guard let self else { return }
            let recognized = passportMRZ(image)
            let mrz = TGPassportMRZ.parseLines(recognized?.components(separatedBy: "\n"))
            let localFile: SecureIdVerificationDocument = .local(SecureIdVerificationLocalDocument(id: arc4random64(), resource: LocalFileReferenceMediaResource(localFilePath: file, randomId: arc4random64()), state: .uploading(0)))
            if let mrz, relative.isEqualToMRZ(mrz) {
                self.applyMrzToIdentity(mrz: mrz, front: false)
            }
            self.backSideFile[relative.valueKey] = localFile
            self.syncDocumentContext()
            self.notifyIdentity()
        }
    }

    private func applyMrzToIdentity(mrz: TGPassportMRZ, front: Bool) {
        guard var active = activeIdentity else { return }
        var citizenship = active.mrzDraft?.citizenship ?? active.loadedDraft.citizenship
        var residence = active.residenceOverride ?? active.mrzDraft?.residence ?? active.loadedDraft.residence
        if front, let path = Bundle.main.path(forResource: "countries", ofType: nil), let filedata = try? String(contentsOfFile: path) {
            for line in filedata.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: ";")
                if parts.count >= 2, let symbols = parts.last?.components(separatedBy: ",") {
                    if symbols.contains(mrz.nationality) && citizenship.isEmpty { citizenship = parts[1] }
                    if symbols.contains(mrz.issuingCountry) && residence.isEmpty { residence = parts[1] }
                }
            }
        } else if !front {
            citizenship = mrz.issuingCountry
        }
        let expiryParts = mrzDateFormatter.string(from: mrz.expiryDate).components(separatedBy: ".")
        let birthParts = mrzDateFormatter.string(from: mrz.birthDate).components(separatedBy: ".")
        let first = (front ? mrz.firstName?.lowercased().capitalizingFirstLetter() : mrz.firstName) ?? ""
        let last = (front ? mrz.lastName?.lowercased().capitalizingFirstLetter() : mrz.lastName) ?? ""
        let gender = SecureIdGender.gender(from: mrz) == .female ? "female" : "male"
        active.mrzDraft = PassportIdentityDraft(
            firstName: first,
            middleName: "",
            lastName: last,
            firstNameNative: "",
            middleNameNative: "",
            lastNameNative: "",
            gender: gender,
            birthDay: birthParts.count > 0 ? birthParts[0] : "",
            birthMonth: birthParts.count > 1 ? birthParts[1] : "",
            birthYear: birthParts.count > 2 ? birthParts[2] : "",
            citizenship: citizenship,
            residence: residence,
            identifier: mrz.documentNumber,
            expiryDay: expiryParts.count > 0 ? expiryParts[0] : "",
            expiryMonth: expiryParts.count > 1 ? expiryParts[1] : "",
            expiryYear: expiryParts.count > 2 ? expiryParts[2] : ""
        )
        active.mrzVersion += 1
        activeIdentity = active
    }

    func uploadDocuments(slot: String, window: Window) {
        switch slot {
        case "file":
            guard let key = activeAddress?.relative?.valueKey else { return }
            filePanel(with: photoExts, allowMultiple: true, for: window, completion: { [weak self] paths in
                guard let self, let paths else { return }
                self.appendLocalFiles(paths, for: key, isTranslation: false, window: window)
            })
        case "translation":
            guard let key = activeIdentity?.relative?.valueKey ?? activeAddress?.relative?.valueKey else { return }
            filePanel(with: photoExts, allowMultiple: true, for: window, completion: { [weak self] paths in
                guard let self, let paths else { return }
                self.appendLocalFiles(paths, for: key, isTranslation: true, window: window)
            })
        case "front":
            guard let rel = activeIdentity?.relative else { return }
            filePanel(with: photoExts, allowMultiple: false, for: window, completion: { [weak self] paths in
                guard let self, let file = paths?.first else { return }
                self.importFrontMrz(file: file, relative: rel)
            })
        case "back":
            guard let rel = activeIdentity?.relative else { return }
            filePanel(with: photoExts, allowMultiple: false, for: window, completion: { [weak self] paths in
                guard let self, let file = paths?.first else { return }
                self.importBackMrz(file: file, relative: rel)
            })
        case "selfie":
            guard let rel = activeIdentity?.relative else { return }
            filePanel(with: photoExts, allowMultiple: false, for: window, completion: { [weak self] paths in
                guard let self, let path = paths?.first else { return }
                self.imageImports.loadTemporary(file: path, field: rel.valueKey, kind: .selfie) { [weak self] tempPath in
                    guard let self else { return }
                    let localFile: SecureIdVerificationDocument = .local(SecureIdVerificationLocalDocument(id: arc4random64(), resource: LocalFileReferenceMediaResource(localFilePath: tempPath, randomId: arc4random64()), state: .uploading(0)))
                    self.selfies[rel.valueKey] = localFile
                    self.syncDocumentContext()
                    self.notifyIdentity()
                }
            })
        default:
            break
        }
    }

    func removeDocument(slot: String, id: String) {
        switch slot {
        case "file":
            guard let key = activeAddress?.relative?.valueKey else { return }
            files[key]?.removeAll(where: { passportDocId($0) == id })
            syncDocumentContext()
            notifyAddress()
        case "translation":
            if let key = activeIdentity?.relative?.valueKey {
                translations[key]?.removeAll(where: { passportDocId($0) == id })
                syncDocumentContext()
                notifyIdentity()
            } else if let key = activeAddress?.relative?.valueKey {
                translations[key]?.removeAll(where: { passportDocId($0) == id })
                syncDocumentContext()
                notifyAddress()
            }
        case "front":
            guard let key = activeIdentity?.relative?.valueKey else { return }
            imageImports.cancel(field: key, kind: .front)
            frontSideFile.removeValue(forKey: key)
            syncDocumentContext()
            notifyIdentity()
        case "back":
            guard let key = activeIdentity?.relative?.valueKey else { return }
            imageImports.cancel(field: key, kind: .back)
            backSideFile.removeValue(forKey: key)
            syncDocumentContext()
            notifyIdentity()
        case "selfie":
            guard let key = activeIdentity?.relative?.valueKey else { return }
            imageImports.cancel(field: key, kind: .selfie)
            selfies.removeValue(forKey: key)
            syncDocumentContext()
            notifyIdentity()
        default:
            break
        }
    }

    func openGallery(docId: String, from call: LoomCall) {
        guard let accessContext,
              let view = call.origin as? NSView,
              let screen = LoomScreenController.owner(of: view) else { return }
        var docs: [SecureIdVerificationDocument] = []
        if let relKey = activeIdentity?.relative?.valueKey {
            if let f = frontSideFile[relKey] { docs.append(f) }
            if let b = backSideFile[relKey] { docs.append(b) }
            if let s = selfies[relKey] { docs.append(s) }
            docs.append(contentsOf: translations[relKey] ?? [])
        } else if let relKey = activeAddress?.relative?.valueKey {
            docs.append(contentsOf: files[relKey] ?? [])
            docs.append(contentsOf: translations[relKey] ?? [])
        }
        let values = docs.map { doc in
            SecureIdDocumentValue(document: doc, context: accessContext, stableId: AnyHashable(passportDocId(doc)))
        }
        guard let index = values.firstIndex(where: { ($0.stableId.base as? String) == docId }) else { return }
        let content = screen.interactionContent(hidesElement: false) { stableId in
            stableId.base as? String
        }
        AppActions.perform(.passportShowDocumentsGallery, context, (values, index, content))
    }

    func saveAddress(draftValue: Value, window: Window, completion: @escaping (Bool, [String]) -> Void) {
        guard let active = activeAddress else {
            completion(false, [])
            return
        }
        let rec: LoomRecord
        if case let .record(r) = draftValue { rec = r } else { rec = [:] }
        let draft = PassportAddressDraft(
            street1: rec["street1"]?.text ?? "",
            street2: rec["street2"]?.text ?? "",
            city: rec["city"]?.text ?? "",
            region: rec["region"]?.text ?? "",
            countryCode: rec["countryCode"]?.text ?? "",
            postcode: rec["postcode"]?.text ?? ""
        )
        var failed: [String] = []
        var verifiedDocs: [SecureIdVerificationDocumentReference] = []
        var transDocs: [SecureIdVerificationDocumentReference] = []
        if let rel = active.relative {
            for doc in files[rel.valueKey] ?? [] {
                switch doc {
                case let .remote(ref): verifiedDocs.append(.remote(ref))
                case let .local(local):
                    if case let .uploaded(file) = local.state { verifiedDocs.append(.uploaded(file)) } else { failed.append(passportDocId(doc)) }
                }
            }
            for doc in translations[rel.valueKey] ?? [] {
                switch doc {
                case let .remote(ref): transDocs.append(.remote(ref))
                case let .local(local):
                    if case let .uploaded(file) = local.state { transDocs.append(.uploaded(file)) } else { failed.append(passportDocId(doc)) }
                }
            }
            if verifiedDocs.isEmpty { failed.append("uploadScan") }
            if rel.hasTranslation && transDocs.isEmpty && !active.isSettingsEdit { failed.append("uploadTranslation") }
        }
        if active.hasMainField {
            let aErrors = errors[.address] ?? [:]
            if aErrors["street1"] != nil && draft.street1 == active.loadedDraft.street1 { failed.append("street1") }
            if aErrors["street2"] != nil && draft.street2 == active.loadedDraft.street2 { failed.append("street2") }
            if aErrors["city"] != nil && draft.city == active.loadedDraft.city { failed.append("city") }
            if aErrors["region"] != nil && draft.region == active.loadedDraft.region { failed.append("region") }
            if aErrors["country"] != nil && draft.countryCode == active.loadedDraft.countryCode { failed.append("country") }
            if aErrors["postcode"] != nil && draft.postcode == active.loadedDraft.postcode { failed.append("postcode") }
        }
        if let rel = active.relative {
            let rErrors = errors[rel.valueKey] ?? [:]
            for doc in files[rel.valueKey] ?? [] {
                let errKey = passportDocErrorKey(doc)
                if !errKey.isEmpty, rErrors[errKey] != nil { failed.append(passportDocId(doc)) }
            }
            for doc in translations[rel.valueKey] ?? [] {
                let errKey = passportDocErrorKey(doc)
                if !errKey.isEmpty, rErrors[errKey] != nil { failed.append(passportDocId(doc)) }
            }
        }
        if !failed.isEmpty {
            completion(false, failed)
            return
        }

        var toSave: [SecureIdValue] = []
        if let rel = active.relative {
            switch rel {
            case .bankStatement:
                toSave.append(.bankStatement(SecureIdBankStatementValue(verificationDocuments: verifiedDocs, translations: transDocs)))
            case .rentalAgreement:
                toSave.append(.rentalAgreement(SecureIdRentalAgreementValue(verificationDocuments: verifiedDocs, translations: transDocs)))
            case .utilityBill:
                toSave.append(.utilityBill(SecureIdUtilityBillValue(verificationDocuments: verifiedDocs, translations: transDocs)))
            case .passportRegistration:
                toSave.append(.passportRegistration(SecureIdPassportRegistrationValue(verificationDocuments: verifiedDocs, translations: transDocs)))
            case .temporaryRegistration:
                toSave.append(.temporaryRegistration(SecureIdTemporaryRegistrationValue(verificationDocuments: verifiedDocs, translations: transDocs)))
            default:
                break
            }
        }
        if active.hasMainField {
            toSave.append(.address(SecureIdAddressValue(street1: draft.street1, street2: draft.street2, city: draft.city, state: draft.region, countryCode: draft.countryCode, postcode: draft.postcode)))
        }
        let existingAddr = searchValue(.address)
        if active.loadedDraft == draft, active.relative == nil, toSave.last == existingAddr {
            completion(true, [])
            return
        }
        saveValues(toSave, window: window) { ok in
            completion(ok, [])
        }
    }

    func saveIdentity(draftValue: Value, window: Window, completion: @escaping (Bool, [String]) -> Void) {
        guard let active = activeIdentity else {
            completion(false, [])
            return
        }
        let rec: LoomRecord
        if case let .record(r) = draftValue { rec = r } else { rec = [:] }
        let draft = PassportIdentityDraft(
            firstName: rec["firstName"]?.text ?? "",
            middleName: rec["middleName"]?.text ?? "",
            lastName: rec["lastName"]?.text ?? "",
            firstNameNative: rec["firstNameNative"]?.text ?? "",
            middleNameNative: rec["middleNameNative"]?.text ?? "",
            lastNameNative: rec["lastNameNative"]?.text ?? "",
            gender: rec["gender"]?.text ?? "",
            birthDay: rec["birthDay"]?.text ?? "",
            birthMonth: rec["birthMonth"]?.text ?? "",
            birthYear: rec["birthYear"]?.text ?? "",
            citizenship: rec["citizenship"]?.text ?? "",
            residence: rec["residence"]?.text ?? "",
            identifier: rec["identifier"]?.text ?? "",
            expiryDay: rec["expiryDay"]?.text ?? "",
            expiryMonth: rec["expiryMonth"]?.text ?? "",
            expiryYear: rec["expiryYear"]?.text ?? ""
        )

        var failed: [String] = []
        var transDocs: [SecureIdVerificationDocumentReference] = []
        var frontRef: SecureIdVerificationDocumentReference?
        var backRef: SecureIdVerificationDocumentReference?
        var selfieRef: SecureIdVerificationDocumentReference?

        if let rel = active.relative {
            if let doc = frontSideFile[rel.valueKey] {
                switch doc {
                case let .remote(ref): frontRef = .remote(ref)
                case let .local(local):
                    if case let .uploaded(file) = local.state { frontRef = .uploaded(file) } else { failed.append(passportDocId(doc)) }
                }
            } else {
                failed.append("uploadFront")
            }
            if rel.hasBacksideDocument {
                if let doc = backSideFile[rel.valueKey] {
                    switch doc {
                    case let .remote(ref): backRef = .remote(ref)
                    case let .local(local):
                        if case let .uploaded(file) = local.state { backRef = .uploaded(file) } else { failed.append(passportDocId(doc)) }
                    }
                } else {
                    failed.append("uploadBack")
                }
            }
            if let doc = selfies[rel.valueKey] {
                switch doc {
                case let .remote(ref): selfieRef = .remote(ref)
                case let .local(local):
                    if case let .uploaded(file) = local.state { selfieRef = .uploaded(file) } else { failed.append(passportDocId(doc)) }
                }
            } else if rel.hasSelfie && !active.isSettingsEdit {
                failed.append("uploadSelfie")
            }
            for doc in translations[rel.valueKey] ?? [] {
                switch doc {
                case let .remote(ref): transDocs.append(.remote(ref))
                case let .local(local):
                    if case let .uploaded(file) = local.state { transDocs.append(.uploaded(file)) } else { failed.append(passportDocId(doc)) }
                }
            }
            if rel.hasTranslation && transDocs.isEmpty && !active.isSettingsEdit {
                failed.append("uploadTranslation")
            }
        }

        if active.primary != nil {
            let pdErrors = errors[.personalDetails] ?? [:]
            if pdErrors["firstName"] != nil && draft.firstName == active.loadedDraft.firstName { failed.append("firstName") }
            if pdErrors["middleName"] != nil && draft.middleName == active.loadedDraft.middleName { failed.append("middleName") }
            if pdErrors["lastName"] != nil && draft.lastName == active.loadedDraft.lastName { failed.append("lastName") }
            if pdErrors["firstNameNative"] != nil && draft.firstNameNative == active.loadedDraft.firstNameNative { failed.append("firstNameNative") }
            if pdErrors["middleNameNative"] != nil && draft.middleNameNative == active.loadedDraft.middleNameNative { failed.append("middleNameNative") }
            if pdErrors["lastNameNative"] != nil && draft.lastNameNative == active.loadedDraft.lastNameNative { failed.append("lastNameNative") }
            if pdErrors["birthday"] != nil && (draft.birthDay == active.loadedDraft.birthDay && draft.birthMonth == active.loadedDraft.birthMonth && draft.birthYear == active.loadedDraft.birthYear) { failed.append("birthDay") }
            if pdErrors["citizenship"] != nil && draft.citizenship == active.loadedDraft.citizenship { failed.append("citizenship") }
            if pdErrors["residence"] != nil && draft.residence == active.loadedDraft.residence { failed.append("residence") }
            if pdErrors["gender"] != nil && draft.gender == active.loadedDraft.gender { failed.append("gender") }
        }
        if let rel = active.relative {
            let rErrors = errors[rel.valueKey] ?? [:]
            if rErrors["identifier"] != nil && draft.identifier == active.loadedDraft.identifier { failed.append("identifier") }
            if rErrors["expiryDate"] != nil && (draft.expiryDay == active.loadedDraft.expiryDay && draft.expiryMonth == active.loadedDraft.expiryMonth && draft.expiryYear == active.loadedDraft.expiryYear) { failed.append("expiryDay") }
            if rErrors["front_side"] != nil, case .remote = frontRef, let doc = frontSideFile[rel.valueKey] { failed.append(passportDocId(doc)) }
            if rErrors["reverse_side"] != nil, case .remote = backRef, let doc = backSideFile[rel.valueKey] { failed.append(passportDocId(doc)) }
            if rErrors["selfie"] != nil, case .remote = selfieRef, let doc = selfies[rel.valueKey] { failed.append(passportDocId(doc)) }
            for doc in translations[rel.valueKey] ?? [] {
                let errKey = passportDocErrorKey(doc)
                if !errKey.isEmpty, rErrors[errKey] != nil { failed.append(passportDocId(doc)) }
            }
        }
        if !failed.isEmpty {
            completion(false, failed)
            return
        }

        var toSave: [SecureIdValue] = []
        if let primary = active.primary {
            guard let bDay = Int32(draft.birthDay), let bMonth = Int32(draft.birthMonth), let bYear = Int32(draft.birthYear) else {
                completion(false, ["birthDay"])
                return
            }
            let gender: SecureIdGender = draft.gender == "female" ? .female : .male
            var nativeName: SecureIdPersonName?
            if case let .personalDetails(hasNative) = primary, hasNative, !draft.firstNameNative.isEmpty && !draft.lastNameNative.isEmpty {
                nativeName = SecureIdPersonName(firstName: draft.firstNameNative, lastName: draft.lastNameNative, middleName: draft.middleNameNative)
            }
            toSave.append(.personalDetails(SecureIdPersonalDetailsValue(
                latinName: SecureIdPersonName(firstName: draft.firstName, lastName: draft.lastName, middleName: draft.middleName),
                nativeName: nativeName,
                birthdate: SecureIdDate(day: bDay, month: bMonth, year: bYear),
                countryCode: draft.citizenship,
                residenceCountryCode: draft.residence,
                gender: gender
            )))
        }
        if let rel = active.relative {
            let expiryDate: SecureIdDate?
            if let eDay = Int32(draft.expiryDay), let eMonth = Int32(draft.expiryMonth), let eYear = Int32(draft.expiryYear) {
                expiryDate = SecureIdDate(day: eDay, month: eMonth, year: eYear)
            } else {
                expiryDate = nil
            }
            let existingSelfie = searchValue(rel.valueKey)?.selfieVerificationDocument
            switch rel.valueKey {
            case .idCard:
                toSave.append(.idCard(SecureIdIDCardValue(identifier: draft.identifier, expiryDate: expiryDate, verificationDocuments: [], translations: transDocs, selfieDocument: selfieRef ?? existingSelfie, frontSideDocument: frontRef, backSideDocument: backRef)))
            case .passport:
                toSave.append(.passport(SecureIdPassportValue(identifier: draft.identifier, expiryDate: expiryDate, verificationDocuments: [], translations: transDocs, selfieDocument: selfieRef ?? existingSelfie, frontSideDocument: frontRef)))
            case .driversLicense:
                toSave.append(.driversLicense(SecureIdDriversLicenseValue(identifier: draft.identifier, expiryDate: expiryDate, verificationDocuments: [], translations: transDocs, selfieDocument: selfieRef ?? existingSelfie, frontSideDocument: frontRef, backSideDocument: backRef)))
            case .internalPassport:
                toSave.append(.internalPassport(SecureIdInternalPassportValue(identifier: draft.identifier, expiryDate: expiryDate, verificationDocuments: [], translations: transDocs, selfieDocument: selfieRef ?? existingSelfie, frontSideDocument: frontRef)))
            default:
                break
            }
        }
        let existingDetails = searchValue(.personalDetails)
        if active.loadedDraft == draft, active.relative == nil, toSave.last == existingDetails {
            completion(true, [])
            return
        }
        saveValues(toSave, window: window) { ok in
            completion(ok, [])
        }
    }

    func makeLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.passport])
        func window(for call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }

        libraries.implementSource("passport.state") { _, _, update in
            self.subscribeMain(update)
        }
        libraries.implementSource("passport.emailState") { _, _, update in
            self.subscribeEmail(update)
        }
        libraries.implementSource("passport.phoneState") { _, _, update in
            self.subscribePhone(update)
        }
        libraries.implementSource("passport.addressState") { _, _, update in
            self.subscribeAddress(update)
        }
        libraries.implementSource("passport.identityState") { _, _, update in
            self.subscribeIdentity(update)
        }

        libraries.implement("passport.isValidEmail") { args in
            .bool(isValidEmail(args.first?.text ?? ""))
        }
        libraries.implement("passport.filterLatin") { args in
            PassportLoomLibrary.filterLatin(args.first?.text ?? "", includeNumbers: args.count > 1 && args[1].isTruthy)
        }
        libraries.implement("passport.clampDate") { args in
            PassportLoomLibrary.clampDate(day: args.count > 0 ? args[0].text : "", month: args.count > 1 ? args[1].text : "", year: args.count > 2 ? args[2].text : "")
        }

        libraries.implementAction("passport.checkPassword") { args, call in
            guard let event = args.first?.text else { return }
            let field = (call.origin as? LoomView)?.secretField("passport.password")
            let password = field?.text ?? ""
            self.typedSecretMismatch = nil
            self.verifyPassword(password) { result in
                if result == "secretMismatch" {
                    self.typedSecretMismatch = password
                } else if result == "ok" {
                    field?.clear()
                }
                call.send(event, [.string(result)])
            }
        }
        libraries.implementAction("passport.resetSecretMismatch") { _, call in
            guard let password = self.typedSecretMismatch ?? self.temporaryPasswordMismatch else { return }
            self.typedSecretMismatch = nil
            self.temporaryPasswordMismatch = nil
            (call.origin as? LoomView)?.secretField("passport.password").clear()
            self.resetSecretMismatch(password: password, window: window(for: call))
        }
        libraries.implementAction("passport.dismissSecretMismatch") { _, _ in
            self.typedSecretMismatch = nil
        }
        libraries.implementAction("passport.confirmEmailCode") { args, call in
            guard let event = args.first?.text else { return }
            let field = (call.origin as? LoomView)?.secretField("passport.emailCode")
            self.confirmEmailCode(String((field?.text ?? "").filter { $0.isASCII && $0.isNumber }), window: window(for: call)) { error in
                if error.isEmpty { field?.clear() }
                call.send(event, [.string(error)])
            }
        }
        libraries.implementAction("passport.abortVerification") { _, call in
            self.abortVerification(window: window(for: call))
        }
        libraries.implementAction("passport.openCreatePassword") { _, call in
            self.pushScreen("passport.create_password", from: call)
        }
        libraries.implementAction("passport.checkNewPassword") { args, call in
            guard let event = args.first?.text else { return }
            let view = call.origin as? LoomView
            let password = view?.secretField("passport.newPassword").text ?? ""
            let repeated = view?.secretField("passport.repeatPassword").text ?? ""
            call.send(event, [.bool(password.isEmpty), .bool(repeated.isEmpty), .bool(!password.isEmpty && !repeated.isEmpty && password != repeated)])
        }
        libraries.implementAction("passport.createPassword") { args, call in
            guard args.count >= 2 else { return }
            let email = args[1].text
            let password = (call.origin as? LoomView)?.secretField("passport.newPassword").text ?? ""
            self.createPassword(password: password, hint: args[0].text, email: email.isEmpty ? nil : email)
        }
        libraries.implementAction("passport.requestRecoveryCode") { args, call in
            let event = args.first?.text ?? ""
            self.requestRecoveryCode(from: call, window: window(for: call)) { ok in
                if !event.isEmpty { call.send(event, [.bool(ok)]) }
            }
        }
        libraries.implementAction("passport.recoverPassword") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            self.recoverPassword(code: args[1].text, window: window(for: call)) { ok in
                call.send(event, [.bool(ok)])
            }
        }
        libraries.implementAction("passport.openField") { args, call in
            self.openField(id: args.first?.text ?? "", from: call, window: window(for: call))
        }
        libraries.implementAction("passport.authorize") { args, call in
            let event = args.first?.text ?? ""
            self.authorize(window: window(for: call)) { error in
                if !event.isEmpty { call.send(event, [.string(error)]) }
            }
        }
        libraries.implementAction("passport.markEmptyErrors") { _, _ in
            self.emptyErrors = true
            self.notifyMain()
        }
        libraries.implementAction("passport.deletePassport") { args, call in
            let event = args.first?.text ?? ""
            let keys = self.values.map { $0.value.key }
            self.deleteValues(keys, window: window(for: call)) { ok in
                if !event.isEmpty { call.send(event, [.bool(ok)]) }
            }
        }
        libraries.implementAction("passport.openPrivacy") { _, _ in
            if let url = self.encryptedForm?.termsUrl {
                LinkHooks.shared.openExternalLink(url, false)
            }
        }
        libraries.implementAction("passport.didCancel") { _, _ in
            self.didCancel()
        }
        libraries.implementAction("passport.saveDefaultEmail") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            self.saveValues([.email(SecureIdEmailValue(email: args[1].text))], window: window(for: call)) { ok in
                call.send(event, [.bool(ok)])
            }
        }
        libraries.implementAction("passport.prepareEmail") { [self] args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let email = args[1].text
            let w = window(for: call)
            self.emailVerifyDisposable.set(showModalProgress(signal: secureIdPrepareEmailVerification(network: self.context.account.network, value: SecureIdEmailValue(email: email)) |> deliverOnMainQueue, for: w).start(next: { [weak self] payload in
                guard let self else { return }
                self.pendingEmailVerify = (email: email, length: payload.length, payload: payload)
                self.notifyEmail()
                call.send(event, [.bool(true)])
            }, error: { _ in
                call.send(event, [.bool(false)])
            }))
        }
        libraries.implementAction("passport.commitEmail") { [self] args, call in
            guard args.count >= 2, let ctx = self.accessContext, let pending = self.pendingEmailVerify else {
                if let event = args.first?.text { call.send(event, [.bool(false)]) }
                return
            }
            let event = args[0].text
            let w = window(for: call)
            self.emailVerifyDisposable.set(showModalProgress(signal: secureIdCommitEmailVerification(postbox: self.context.account.postbox, network: self.context.account.network, context: ctx, payload: pending.payload, code: args[1].text) |> deliverOnMainQueue, for: w).start(error: { _ in
                call.send(event, [.bool(false)])
            }, completed: { [weak self] in
                guard let self else { return }
                self.saveValues([.email(SecureIdEmailValue(email: pending.email))], window: w) { ok in
                    call.send(event, [.bool(ok)])
                }
            }))
        }
        libraries.implementAction("passport.clearEmailIntermediate") { _, _ in
            self.pendingEmailVerify = nil
            self.notifyEmail()
        }
        libraries.implementAction("passport.submitPhone") { [self] args, call in
            guard args.count >= 2, let ctx = self.accessContext else { return }
            let event = args[0].text
            let phone = args[1].text
            let w = window(for: call)
            let saveSignal = saveSecureIdValue(postbox: self.context.account.postbox, network: self.context.account.network, context: ctx, value: .phone(SecureIdPhoneValue(phone: phone)), uploadedFiles: [:]) |> deliverOnMainQueue
            self.phoneVerifyDisposable.set(showModalProgress(signal: saveSignal, for: w).start(next: { [weak self] value in
                guard let self else { return }
                self.applyUpdatedValues([value], replacing: false)
                self.clearErrors(for: value.value.key)
                self.emptyErrors = false
                self.notifyAll()
                call.send(event, [.string("saved")])
            }, error: { [weak self] _ in
                guard let self else { return }
                self.phoneVerifyDisposable.set(showModalProgress(signal: secureIdPreparePhoneVerification(network: self.context.account.network, value: SecureIdPhoneValue(phone: phone)) |> deliverOnMainQueue, for: w).start(next: { [weak self] payload in
                    guard let self else { return }
                    self.pendingPhoneVerify = (phone: phone, payload: payload)
                    let length: Int
                    if case let .sms(l) = payload.type { length = Int(l) } else { length = 0 }
                    self.pushScreen("passport.phone_confirm", from: call, state: ["phoneFormatted": .string(formatPhoneNumber(phone)), "codeLength": .int(length)])
                    call.send(event, [.string("confirm")])
                }, error: { error in
                    alert(for: w, info: "\(error)")
                    call.send(event, [.string("error")])
                }))
            }))
        }
        libraries.implementAction("passport.selectPhoneCountry") { [self] args, _ in
            guard let id = args.first?.asString else { return }
            self.phoneFields.selectCountry(id: id)
        }
        libraries.implementAction("passport.readPhone") { [self] args, call in
            guard let event = args.first?.text else { return }
            call.send(event, [.string(self.phoneFields.submissionValue)])
        }
        libraries.implementAction("passport.commitPhone") { [self] args, call in
            guard args.count >= 2, let ctx = self.accessContext, let pending = self.pendingPhoneVerify else {
                if let event = args.first?.text { call.send(event, [.bool(false)]) }
                return
            }
            let event = args[0].text
            let w = window(for: call)
            self.phoneVerifyDisposable.set(showModalProgress(signal: secureIdCommitPhoneVerification(postbox: self.context.account.postbox, network: self.context.account.network, context: ctx, payload: pending.payload, code: args[1].text) |> deliverOnMainQueue, for: w).start(next: { [weak self] value in
                guard let self else { return }
                self.applyUpdatedValues([value], replacing: false)
                self.notifyAll()
                call.send(event, [.bool(true)])
            }, error: { _ in
                call.send(event, [.bool(false)])
            }))
        }
        libraries.implementAction("passport.pickCountry") { args, call in
            guard args.count >= 3 else { return }
            let event = args[0].text
            let title = args[1].text
            let selected = args[2].text
            let items = self.countries.map { ValuesSelectorValue(localized: $0.name, value: $0.code) }
            if let modal = ValuesSelectorModalController(values: items, selected: items.first(where: { $0.value == selected }), title: title, onComplete: { picked in
                call.send(event, [.string(picked.value), .string(picked.localized)])
            }) { showModal(with: modal, for: window(for: call)) }
        }
        libraries.implementAction("passport.pickGender") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            let selected = args[1].text
            let items = [
                ValuesSelectorValue(localized: L.secureId.genderMale, value: "male"),
                ValuesSelectorValue(localized: L.secureId.genderFemale, value: "female"),
            ]
            if let modal = ValuesSelectorModalController(values: items, selected: items.first(where: { $0.value == selected }), title: L.secureId.identityPlaceholderGender, onComplete: { picked in
                call.send(event, [.string(picked.value), .string(picked.localized)])
            }) { showModal(with: modal, for: window(for: call)) }
        }
        libraries.implementAction("passport.setResidence") { args, _ in
            guard var active = self.activeIdentity else { return }
            active.residenceOverride = args.first?.text ?? ""
            self.activeIdentity = active
            self.notifyIdentity()
        }
        libraries.implementAction("passport.uploadDocuments") { args, call in
            self.uploadDocuments(slot: args.first?.text ?? "", window: window(for: call))
        }
        libraries.implementAction("passport.removeDocument") { args, _ in
            guard args.count >= 2 else { return }
            self.removeDocument(slot: args[0].text, id: args[1].text)
        }
        libraries.implementAction("passport.openGallery") { args, call in
            self.openGallery(docId: args.first?.text ?? "", from: call)
        }
        libraries.implementAction("passport.saveAddress") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            self.saveAddress(draftValue: args[1], window: window(for: call)) { ok, failed in
                call.send(event, [.bool(ok), .list(failed.map(Value.string))])
            }
        }
        libraries.implementAction("passport.deleteAddress") { args, call in
            guard let active = self.activeAddress else { return }
            let event = args.first?.text ?? ""
            let includePrimary = args.count > 1 && args[1].isTruthy
            var keys: [SecureIdValueKey] = []
            if let rel = active.relative { keys.append(rel.valueKey) }
            if includePrimary { keys.append(active.field.valueKey) }
            self.deleteValues(keys, window: window(for: call)) { ok in
                if !event.isEmpty { call.send(event, [.bool(ok)]) }
            }
        }
        libraries.implementAction("passport.clearAddressIntermediate") { _, _ in
            self.activeAddress = nil
            self.applyUpdatedValues(self.values, replacing: true)
            self.notifyMain()
        }
        libraries.implementAction("passport.saveIdentity") { args, call in
            guard args.count >= 2 else { return }
            let event = args[0].text
            self.saveIdentity(draftValue: args[1], window: window(for: call)) { ok, failed in
                call.send(event, [.bool(ok), .list(failed.map(Value.string))])
            }
        }
        libraries.implementAction("passport.deleteIdentity") { args, call in
            guard let active = self.activeIdentity else { return }
            let event = args.first?.text ?? ""
            let includePrimary = args.count > 1 && args[1].isTruthy
            var keys: [SecureIdValueKey] = []
            if let rel = active.relative { keys.append(rel.valueKey) }
            if includePrimary || (active.primary != nil && active.relative == nil) { keys.append(active.field.valueKey) }
            self.deleteValues(keys, window: window(for: call)) { ok in
                if !event.isEmpty { call.send(event, [.bool(ok)]) }
            }
        }
        libraries.implementAction("passport.clearIdentityIntermediate") { _, _ in
            self.imageImports.dispose()
            self.activeIdentity = nil
            self.applyUpdatedValues(self.values, replacing: true)
            self.notifyMain()
        }
        return libraries
    }
}

enum PassportLoomLibrary {
    static func mapFieldKey(_ raw: String) -> String {
        switch raw {
        case "street_line1": return "street1"
        case "street_line2": return "street2"
        case "post_code": return "postcode"
        case "state": return "region"
        case "country_code": return "country"
        case "first_name": return "firstName"
        case "middle_name": return "middleName"
        case "last_name": return "lastName"
        case "first_name_native": return "firstNameNative"
        case "middle_name_native": return "middleNameNative"
        case "last_name_native": return "lastNameNative"
        case "birth_date": return "birthday"
        case "expiry_date": return "expiryDate"
        case "document_no": return "identifier"
        case "residence_country_code": return "residence"
        default: return raw
        }
    }

    static func filterLatin(_ text: String, includeNumbers: Bool) -> Value {
        let allowed = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz" + (includeNumbers ? "0987654321-" : "")
        let updated = text.trimmingCharacters(in: CharacterSet(charactersIn: allowed).inverted)
        return .record(["text": .string(updated), "invalid": .bool(updated != text)])
    }

    static func clampDate(day: String, month: String, year: String) -> Value {
        var d = String(day.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.prefix(2))
        var m = String(month.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.prefix(2))
        var y = String(year.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.prefix(4))
        var parsedYear: Int?
        var parsedMonth: Int?
        var parsedDay: Int?
        if y.count == 4, let yi = Int(y) {
            y = "\(yi)"
            parsedYear = yi
        }
        if !m.isEmpty, let mi = Int(m) {
            let clamped = min(mi, 12)
            if clamped == 0 {
                m = "0"
            } else {
                m = m.count == 2 && clamped < 10 ? "0\(clamped)" : "\(clamped)"
                parsedMonth = clamped
            }
        }
        if !d.isEmpty, let di = Int(d) {
            var maxDay = 31
            if let py = parsedYear, let pm = parsedMonth {
                var comps = DateComponents()
                comps.year = py
                comps.month = pm
                comps.day = 1
                let cal = Calendar(identifier: .gregorian)
                if let date = cal.date(from: comps), let range = cal.range(of: .day, in: .month, for: date) {
                    maxDay = range.count
                }
            }
            let clamped = min(di, maxDay)
            if clamped == 0 {
                d = "0"
            } else {
                d = d.count == 2 && clamped < 10 ? "0\(clamped)" : "\(clamped)"
                parsedDay = clamped
            }
        }
        return .record([
            "day": .string(d),
            "month": .string(m),
            "year": .string(y),
            "valid": .bool(parsedDay != nil && parsedMonth != nil && parsedYear != nil),
        ])
    }

    static func mainRecord(mode: String, isRequest: Bool, hasRecoveryEmail: Bool = false, hasPendingEmail: Bool = false, hasValues: Bool = false, botName: String = "", botAvatar: String = "", passwordError: String = "", temporaryPasswordMismatch: Bool = false, pendingPattern: String = "", pendingCodeLength: Int = 0, emailCodeError: String = "", policyText: String = "", termsUrl: String = "", canAuthorize: Bool = false, firstInvalidId: String = "", savedFields: [Value] = [], fields: [Value] = []) -> Value {
        .record([
            "ready": .bool(true),
            "mode": .string(mode),
            "isRequest": .bool(isRequest),
            "hasRecoveryEmail": .bool(hasRecoveryEmail),
            "hasPendingEmail": .bool(hasPendingEmail),
            "hasValues": .bool(hasValues),
            "botName": .string(botName),
            "botAvatar": .string(botAvatar),
            "passwordError": .string(isRequest ? passwordError : ""),
            "temporaryPasswordMismatch": .bool(temporaryPasswordMismatch),
            "pendingPattern": .string(pendingPattern),
            "pendingCodeLength": .int(pendingCodeLength),
            "emailCodeError": .string(emailCodeError),
            "policyText": .string(policyText),
            "termsUrl": .string(termsUrl),
            "canAuthorize": .bool(canAuthorize),
            "firstInvalidId": .string(firstInvalidId),
            "savedFields": .list(savedFields),
            "fields": .list(fields),
        ])
    }

    static func makeImages(account: Account) -> (avatars: LoomPeerAvatars, media: LoomMediaImages) {
        let icons = LoomImagePipeline()
        icons.register("passportIcon:") { name, _, scale, update in
            let kind = String(name.dropFirst("passportIcon:".count))
            let spec: (String, UInt32)?
            switch kind {
            case "identity": spec = ("person.crop.rectangle", 0xf5a238)
            case "address": spec = ("house.fill", 0x63c866)
            case "phone": spec = ("phone.fill", 0x428cfa)
            case "email": spec = ("envelope.fill", 0x9a6ef0)
            default: spec = nil
            }
            update(spec.flatMap { passportRowIconImage(symbol: $0.0, color: NSColor(rgb: $0.1), scale: scale) }, true)
            return nil
        }
        let media = LoomMediaImages(fallback: icons)
        let avatars = LoomPeerAvatars(account: account, fallback: media, placeholderFont: { _ in .avatar(20) })
        return (avatars, media)
    }

    static func make(context: any AccountContextProtocol, peer: Peer, request: inAppSecureIdRequest?, form: EncryptedSecureIdForm?) -> (libraries: LoomLibraries, images: LoomPeerAvatars, meta: [String: Value]) {
        let session = PassportSession(context: context, peer: peer, request: request, form: form)
        var meta: [String: Value] = ["analytics": .string(form == nil ? "passport.settings" : "passport")]
        if form != nil {
            meta["backIcon"] = .string("close")
        }
        return (session.makeLibraries(), session.avatars, meta)
    }
}
