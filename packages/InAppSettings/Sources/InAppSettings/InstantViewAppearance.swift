
import SwiftSignalKit
import TelegramCore

public enum InstantPageThemeType: Int32 {
    case light = 0
    case dark = 1
    case sepia = 2
    case gray = 3
}

public struct InstantViewAppearance: Codable, SettingsRecord, Equatable {
    public var fontSerif: Bool
    public static var defaultSettings: InstantViewAppearance {
        return InstantViewAppearance(fontSerif: false)
    }
}

public func updateInstantViewAppearanceSettingsInteractively(engine: TelegramEngine, _ f: @escaping (InstantViewAppearance) -> InstantViewAppearance) -> Signal<Void, NoError> {
    return engine.updateSetting(ApplicationSpecificPreferencesKeys.instantViewAppearance, default: .defaultSettings, f)
}

public func ivAppearance(engine: TelegramEngine) -> Signal<InstantViewAppearance, NoError> {
    return engine.observeSetting(ApplicationSpecificPreferencesKeys.instantViewAppearance, default: InstantViewAppearance.defaultSettings)
}
