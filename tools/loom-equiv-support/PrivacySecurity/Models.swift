import Foundation

typealias PeerId = Int
struct SelectivePrivacyPeer {
    let userCount: Int
}

typealias Peers = [PeerId: SelectivePrivacyPeer]
enum SelectivePrivacySettings {
    case disableEveryone(Peers, Bool, Bool, Bool)
    case enableEveryone(Peers)
    case enableContacts(Peers, Peers, Bool, Bool)
}

struct StarsAmount {
    let nanos: Int32 = 0
    let value: Int64
}

struct GlobalPrivacySettings {
    enum NonContactChatsPrivacy {
        case everybody, requirePremium, paidMessages(StarsAmount)
    }
    var nonContactChatsPrivacy: NonContactChatsPrivacy
}

struct AccountPrivacySettings {
    var phoneNumber: SelectivePrivacySettings
    var presence: SelectivePrivacySettings
    var groupInvitations: SelectivePrivacySettings
    var voiceCalls: SelectivePrivacySettings
    var profilePhoto: SelectivePrivacySettings
    var bio: SelectivePrivacySettings
    var giftsAutoSave: SelectivePrivacySettings
    var birthday: SelectivePrivacySettings
    var savedMusic: SelectivePrivacySettings
    var forwards: SelectivePrivacySettings
    var voiceMessages: SelectivePrivacySettings
    var globalSettings: GlobalPrivacySettings
    var messageAutoremoveTimeout: Int32?
    var accountRemovalTimeout: Int32
}

enum TwoStepVeriticationAccessConfiguration { case set, notSet }
enum RecentPeers { case disabled, peers }
struct TelegramPasskey {}
struct TelegramUser { let phone: String? }
struct ContentSettingsConfiguration {
    let canAdjustSensitiveContent: Bool
    let sensitiveContentEnabled: Bool
}

struct Configuration {
    var data: [String: Any]?
    func getBoolValue(_ key: String, orElse value: Bool) -> Bool { data?[key] as? Bool ?? value }
}

protocol AccountContextProtocol {
    var myPeer: Any? { get }
    var debug: Bool { get }
    var appConfiguration: Configuration { get }
}

struct FixtureContext: AccountContextProtocol {
    var myPeer: Any?
    var debug: Bool
    var appConfiguration: Configuration
    var sharedContext: Self { self }
    var appEncryptionValue: Self { self }
    var account: Self { self }
    var id: Self { self }
    var int64: Int64 { 0 }
    func hasPasscode() -> Bool { false }
}

enum FastSettings {
    static func isSecretChatWebPreviewAvailable(for id: Int64) -> Bool? { nil }
}
var appAppearance = Appearance()
struct Appearance { var languageCode = "en" }
