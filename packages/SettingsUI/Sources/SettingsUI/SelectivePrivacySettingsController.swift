import TelegramCore
import TelegramContext
import InputDataUI

public enum SelectivePrivacySettingsKind: String {
    case presence, groupInvitations, voiceCalls, profilePhoto, forwards, phoneNumber, voiceMessages, bio, birthday, gifts, savedMusic

    var path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings> {
        PrivacyRuleDraft.descriptor(self).path
    }

    var callSettings: Bool {
        switch self {
        case .voiceCalls, .voiceMessages, .gifts, .savedMusic: return true
        default: return false
        }
    }

    var updatesP2P: Bool {
        switch self {
        case .voiceCalls, .bio, .birthday, .voiceMessages, .gifts, .savedMusic: return true
        default: return false
        }
    }
}

public struct PrivacyRuleInput {
    typealias Update = (SelectivePrivacySettings, SelectivePrivacySettings?, Bool?, GlobalPrivacySettings?) -> Void
    let kind: SelectivePrivacySettingsKind
    let current: SelectivePrivacySettings
    var calls: SelectivePrivacySettings?
    var discovery: Bool?
    var global: GlobalPrivacySettings?
    var updated: Update?
}

extension PrivacyRuleInput {
    public init(shortcut kind: SelectivePrivacySettingsKind, settings: AccountPrivacySettings) {
        self.init(kind: kind, current: settings[keyPath: kind.path], calls: kind == .voiceCalls ? settings.voiceCallsP2P : nil,
                  discovery: kind == .phoneNumber ? settings.phoneDiscoveryEnabled : nil, global: kind == .phoneNumber ? nil : settings.globalSettings)
    }

    public init(birthday: SelectivePrivacySettings, context: any AccountContextProtocol) {
        self.init(kind: .birthday, current: birthday) { value, _, _, _ in
            AppActions.perform(.settingsUpdatePrivacy, context, (value, .birthday))
        }
    }
}
