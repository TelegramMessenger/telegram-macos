@_exported import SettingsRules
import TelegramCore
import TelegramContext
import InputDataUI
import FeatureNavigation

extension PrivacyRuleInput {
    public init(birthday: SelectivePrivacySettings, context: any AccountContextProtocol) {
        self.init(kind: .birthday, current: birthday) { changes in
            if let value = changes.settings { context.privacyStore?.updatePrivacySettings { $0.birthday = value } }
        }
    }
}
