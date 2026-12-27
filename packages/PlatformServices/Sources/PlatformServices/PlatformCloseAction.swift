import Foundation

public enum PlatformCloseAction: String, CaseIterable {
    case tray, minimize, quit

    private static let key = "closeAction"

    public static var current: PlatformCloseAction {
        get { UserDefaults.settings.string(forKey: key).flatMap(Self.init) ?? .tray }
        set { UserDefaults.settings.set(newValue.rawValue, forKey: key) }
    }
}
