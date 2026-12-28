import Postbox
import SwiftSignalKit
import TelegramCore

public struct PasscodeSettings: Codable, SettingsRecord, Equatable {
    
    public var timeout: Int32?
    
    public static var defaultValue: PasscodeSettings {
        return PasscodeSettings(timeout: 60 * 5)
    }

    private enum CodingKeys: String, CodingKey {
        case timeout = "t"
    }
}

public func passcodeSettings(_ transaction: AccountManagerModifier<TelegramAccountManagerTypes>) -> PasscodeSettings {
    return transaction.getSharedData(ApplicationSharedPreferencesKeys.passcodeSettings)?.get(PasscodeSettings.self) ?? PasscodeSettings.defaultValue
}

public func passcodeSettingsView(_ accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<PasscodeSettings, NoError> {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.passcodeSettings, default: PasscodeSettings.defaultValue)
}

public func updatePasscodeSettings(_ accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping(PasscodeSettings) -> PasscodeSettings) -> Signal<Never, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.passcodeSettings, default: .defaultValue, f) |> ignoreValues
}
