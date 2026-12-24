@_exported import SettingsRules
import TelegramCore
import TelegramContext
import InputDataUI

extension PrivacyRuleInput {
    public init(birthday: SelectivePrivacySettings, context: any AccountContextProtocol) {
        self.init(kind: .birthday, current: birthday) { changes in
            if let value = changes.settings { AppActions.perform(.settingsUpdatePrivacy, context, (value, .birthday)) }
        }
    }
}
