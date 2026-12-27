import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import InAppSettings

public enum AutoNightSchedule : Equatable {
    case sunrise(latitude: Double, longitude: Double, localizedGeo: String?)
    case timeSensitive(from: Int32, to: Int32)
}

public struct AutoNightThemePreferences: Codable, Equatable, SettingsRecord {
    public var schedule: AutoNightSchedule?
    public var systemBased: Bool
    public var theme: DefaultTheme
    public static var defaultSettings: AutoNightThemePreferences { AutoNightThemePreferences() }

    public init(schedule: AutoNightSchedule? = nil, theme: DefaultTheme = DefaultTheme(local: .nightAccent, cloud: nil), systemBased: Bool = true) {
        self.schedule = schedule
        self.theme = theme
        self.systemBased = systemBased
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let type = try container.decode(Int32.self, forKey: "t")
        
        self.theme = try container.decodeIfPresent(DefaultTheme.self, forKey: "defTheme") ?? DefaultTheme(local: .nightAccent, cloud: nil)
        self.systemBased = try container.decode(Bool.self, forKey: "sb")
        switch type {
        case 1:
            let latitude = try container.decode(Double.self, forKey: "la")
            let longitude = try container.decode(Double.self, forKey: "lo")
            let localizedGeo = try container.decodeIfPresent(String.self, forKey: "lg")
            self.schedule = .sunrise(latitude: latitude, longitude: longitude, localizedGeo: localizedGeo)
        case 2:
            let from = try container.decodeIfPresent(Int32.self, forKey: "from") ?? 22
            let to = try container.decodeIfPresent(Int32.self, forKey: "to") ?? 9
            self.schedule = .timeSensitive(from: from, to: to)
        default:
            self.schedule = nil
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        try container.encode(self.theme, forKey: "defTheme")
        try container.encode(self.systemBased, forKey: "sb")
        if let schedule = schedule {
            switch schedule {
            case let .sunrise(latitude, longitude, localizedGeo):
                try container.encode(Int32(1), forKey: "t")
                try container.encode(latitude, forKey: "la")
                try container.encode(longitude, forKey: "lo")
                if let localizedGeo = localizedGeo {
                    try container.encode(localizedGeo, forKey: "lg")
                } else {
                    try container.encodeNil(forKey: "lg")
                }
            case let .timeSensitive(from, to):
                try container.encode(Int32(2), forKey: "t")
                try container.encode(from, forKey: "from")
                try container.encode(to, forKey: "to")
            }
        } else {
            try container.encode(Int32(0), forKey: "t")
        }
    }
    

}


public func autoNightSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<AutoNightThemePreferences, NoError> {
    return accountManager.sharedData(keys: [ApplicationSharedPreferencesKeys.autoNight]) |> map { $0.entries[ApplicationSharedPreferencesKeys.autoNight]?.get(AutoNightThemePreferences.self) ?? AutoNightThemePreferences.defaultSettings }
}

public func updateAutoNightSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (AutoNightThemePreferences) -> AutoNightThemePreferences) -> Signal<Void, NoError> {
    return accountManager.updateSetting(ApplicationSharedPreferencesKeys.autoNight, default: .defaultSettings, f)
}
