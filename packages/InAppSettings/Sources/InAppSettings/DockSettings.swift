import Postbox
import SwiftSignalKit
import TelegramCore

public struct DockSettings: Codable, SettingsRecord, Equatable {
    
    public var iconSelected: String?
    
    public static var defaultSettings: DockSettings {
        return DockSettings(iconSelected: nil)
    }
}

extension DockSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.iconSelected = try container.decodeIfPresent(String.self, forKey: "is")
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encodeIfPresent(self.iconSelected, forKey: "is")

    }
}

public func dockSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<DockSettings, NoError> {
    return accountManager.observeSetting(ApplicationSharedPreferencesKeys.dockSettings, default: DockSettings.defaultSettings)
}

public func updateDockSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (DockSettings) -> DockSettings) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.dockSettings, default: .defaultSettings, f)
}
