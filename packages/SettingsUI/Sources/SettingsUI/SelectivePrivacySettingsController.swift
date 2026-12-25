@_exported import SettingsRules
import TelegramCore
import TelegramContext
import InputDataUI
import FeatureNavigation

extension PrivacyRuleInput {
    init?(_ arguments: LoomScreenArguments) {
        guard let name: String = arguments.native("kind"), let kind = SelectivePrivacySettingsKind(rawValue: name), let settings: AccountPrivacySettings = arguments.native("settings") else { return nil }
        self.init(shortcut: kind, settings: settings)
    }

    public init(birthday: SelectivePrivacySettings, context: any AccountContextProtocol) {
        self.init(kind: .birthday, current: birthday) { changes in
            if let value = changes.settings { context.privacyStore?.updatePrivacySettings { $0.birthday = value } }
        }
    }
}
