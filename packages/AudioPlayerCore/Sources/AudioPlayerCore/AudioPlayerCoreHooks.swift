import Foundation
import TelegramCore
import TGUIKit

public struct AudioPlayerCoreHooks {
    public let confirmLockdownFileAction: (TelegramMediaFile, Window, String, String, String, @escaping (Bool) -> Void) -> Void
    public let restrictsExtendedAutomaticMedia: () -> Bool
    public let allowsExtendedLockdownFile: (TelegramMediaFile) -> Bool

    public init(
        confirmLockdownFileAction: @escaping (TelegramMediaFile, Window, String, String, String, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, completion in
            completion(true)
        },
        restrictsExtendedAutomaticMedia: @escaping () -> Bool = { false },
        allowsExtendedLockdownFile: @escaping (TelegramMediaFile) -> Bool = { _ in true }
    ) {
        self.confirmLockdownFileAction = confirmLockdownFileAction
        self.restrictsExtendedAutomaticMedia = restrictsExtendedAutomaticMedia
        self.allowsExtendedLockdownFile = allowsExtendedLockdownFile
    }

    private static var installed: AudioPlayerCoreHooks?

    public static var shared: AudioPlayerCoreHooks {
        installed ?? AudioPlayerCoreHooks()
    }

    public static func install(_ hooks: AudioPlayerCoreHooks) {
        installed = hooks
    }
}
