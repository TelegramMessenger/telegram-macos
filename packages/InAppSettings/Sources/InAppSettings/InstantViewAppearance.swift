
import Postbox
import SwiftSignalKit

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

public func updateInstantViewAppearanceSettingsInteractively(postbox: Postbox, _ f: @escaping (InstantViewAppearance) -> InstantViewAppearance) -> Signal<Void, NoError> {
    return postbox.updateSetting(ApplicationSpecificPreferencesKeys.instantViewAppearance, default: .defaultSettings, f)
}

public func ivAppearance(postbox: Postbox) -> Signal<InstantViewAppearance, NoError> {
    return postbox.observeSetting(ApplicationSpecificPreferencesKeys.instantViewAppearance, default: InstantViewAppearance.defaultSettings)
}
