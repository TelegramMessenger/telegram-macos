import Foundation
import PlatformServices
import SwiftSignalKit

private let rightToLeftInterfaceKey = "kRightToLeftInterface"
private let rightToLeftInterfacePromise = ValuePromise<Bool>(FastSettings.rightToLeftInterfaceEnabled, ignoreRepeated: true)

extension FastSettings {
    public static var rightToLeftInterfaceEnabled: Bool {
        get {
            return UserDefaults.settings.object(forKey: rightToLeftInterfaceKey) as? Bool ?? false
        }
        set {
            UserDefaults.settings.set(newValue, forKey: rightToLeftInterfaceKey)
            rightToLeftInterfacePromise.set(newValue)
        }
    }

    public static var rightToLeftInterfaceEnabledSignal: Signal<Bool, NoError> {
        return rightToLeftInterfacePromise.get()
    }

    public static func isRightToLeftLanguage(_ codes: [String]) -> Bool {
        for code in codes where !code.isEmpty {
            let base = code.split(separator: "-").first.map(String.init) ?? code
            if Locale.characterDirection(forLanguage: code) == .rightToLeft || Locale.characterDirection(forLanguage: base) == .rightToLeft {
                return true
            }
        }
        return false
    }
}
