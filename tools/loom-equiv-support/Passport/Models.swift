import Foundation
import Localization
import LoomCore

public struct SecureIdVerificationDocumentReference: Equatable {}

struct RemoteFile {
    let id: Int64
    let timestamp: Int32
    let fileHash: Data
}

enum UploadState {
    case uploaded
    case uploading(Float)
}

enum SecureIdVerificationDocument {
    case remote(RemoteFile)
    case local((id: Int64, state: UploadState))
}

struct SecureIdForm {
    let requestedFields: [SecureIdRequestedFormField]
}

struct PendingEmail {
    let pattern: String
    let codeLength: Int?
}

enum PasswordData {
    case notSet(pendingEmail: PendingEmail?)
    case set(String, Bool, PendingEmail?, Bool, Bool)
}

enum PasswordError {
    case limitExceeded, invalid
}

enum EmailError: String, CaseIterable {
    case invalidEmail, invalidCode, expired, flood, generic
}

struct CountryManager {
    struct Country {
        let shortName: String
    }

    func item(bySmallCountryName code: String) -> Country? {
        nil
    }
}

struct Peer {
    let displayTitle: String
    let addressName: String?
    let id: Int
}

enum LoomPeerAvatars {
    static func name(_ id: Int) -> String { "peer_\(id)" }
}

enum LoomMediaImages {
    static func name(_ id: String) -> String { "media_\(id)" }
}

func localizedString(_ key: String) -> String { _NSLocalizedString(key) }

func formatPhoneNumber(_ number: String) -> String { number }

struct EncryptedForm {
    let termsUrl: String?
}

struct Configuration {
    let nativeLanguageByCountry: [String: String]
}

struct SavedValue {
    let value: SecureIdValue
}

class PassportModels {
    var countries = [(code: "FR", name: "France")]
    var botPeer: Peer? = Peer(displayTitle: "Passport Bot", addressName: "travel", id: 12)
    var encryptedForm: EncryptedForm?
    var decryptedForm: SecureIdForm?
    var passwordData: PasswordData? = .set("", true, nil, false, false)
    var passwordSettings: Bool?
    var isSettingsView = false
    var values: [SavedValue] = []
    var emailCodeError: String?
    var passwordError: String?
    var tmpPwd: String?
    var temporaryPasswordMismatch: String?
    var requestMap: [String: PassportFieldRequest] = [:]
    var configuration: Configuration?
    var errors: [SecureIdValueKey: [String: String]] = [:]
    var emptyErrors = false
    var activeAddress: ActiveAddressContext?
    var activeIdentity: ActiveIdentityContext?
    var files: [SecureIdValueKey: [SecureIdVerificationDocument]] = [:]
    var translations: [SecureIdValueKey: [SecureIdVerificationDocument]] = [:]
    var frontSideFile: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    var backSideFile: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    var selfies: [SecureIdValueKey: SecureIdVerificationDocument] = [:]
    let timestampFormatter = DateFormatter()

    func searchValue(_ key: SecureIdValueKey) -> SecureIdValue? {
        values.first(where: { $0.value.key == key })?.value
    }
}
