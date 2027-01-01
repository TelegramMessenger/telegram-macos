import Foundation
import InAppSettings
import Localization
import LoomNavigation
import LoomUI
import SwiftSignalKit

public enum AppInterfaceDirection {
    #if DEBUG
    private static let forced = ProcessInfo.processInfo.environment["TG_RTL_INTERFACE"].map { $0 == "1" }
    #else
    private static let forced: Bool? = nil
    #endif

    static func isRightToLeft(_ language: TelegramLocalization, enabled: Bool, forced: Bool? = nil) -> Bool {
        forced ?? (enabled && InterfaceRules.isRightToLeftLanguage([language.primaryLanguage.languageCode, language.baseLanguageCode, language.pluralizationCode]))
    }

    public static func follow(changed: @escaping (Bool) -> Void = { _ in }) -> Disposable {
        combineLatest(queue: .mainQueue(), languageSignal, DeviceSettings.rightToLeftInterfaceEnabledSignal).start(next: { language, enabled in
            let rightToLeft = isRightToLeft(language, enabled: enabled, forced: forced)
            guard LoomNavigationStage.rightToLeft != rightToLeft else { return }
            LoomNavigationStage.turnPages(rightToLeft: rightToLeft)
            changed(rightToLeft)
        })
    }
}
