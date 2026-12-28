import Postbox
import SwiftSignalKit
import TelegramCore

public struct DockSettings: Codable, SettingsRecord, Equatable {
    
    public var iconSelected: String?
    
    public static var defaultSettings: DockSettings {
        return DockSettings(iconSelected: nil)
    }

    private enum CodingKeys: String, CodingKey {
        case iconSelected = "is"
    }
}

public func dockSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<DockSettings, NoError> {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.dockSettings, default: DockSettings.defaultSettings)
}

public func updateDockSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (DockSettings) -> DockSettings) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.dockSettings, default: .defaultSettings, f)
}
