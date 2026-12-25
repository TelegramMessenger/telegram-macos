import Foundation
import InAppSettings

public struct TelegramUtilsHooks {
    public let isLite: (LiteModeKey) -> Bool

    public init(isLite: @escaping (LiteModeKey) -> Bool) {
        self.isLite = isLite
    }

    private static var installed: TelegramUtilsHooks?
    public static var shared: TelegramUtilsHooks {
        guard let hooks = installed else { fatalError("TelegramUtilsHooks.install must be called before shared presentation is used") }
        return hooks
    }
    public static func install(_ hooks: TelegramUtilsHooks) { installed = hooks }
}
