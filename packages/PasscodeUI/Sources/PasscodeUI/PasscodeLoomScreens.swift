import InputDataUI
import LoomCore
import TelegramContext

public enum PasscodeLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("passcode.coldstart", bundle: .module) { _, arguments in
            guard let lock = arguments.native("lock", as: (any PasscodeLockSession).self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: ColdStartLockLoomLibrary.make(lock),
                meta: PasscodeLockLoomLibrary.meta,
                onClose: { [weak lock] in lock?.disappear() }
            )
        }
        LoomScreenRegistry.registerScreen("settings.passcode", bundle: .module) { environment, arguments in
            if let context = arguments.context,
               let mode = arguments.native("mode", as: PasscodeMode.self) {
                let installsForWallet = arguments.native("installsForWallet", as: Bool.self) ?? false
                let presentation = mode.loom
                return LoomScreenConfiguration(
                    title: environment.context.localize(presentation.title),
                    state: ["mode": .string(presentation.id), "interactive": .bool(true)],
                    libraries: PasscodeLoomLibrary.make(context: context, mode: mode, installsForWallet: installsForWallet),
                    meta: ["analytics": .string(presentation.analytics.rawValue)]
                )
            }
            return LoomScreenConfiguration(libraries: PasscodeLoomLibrary.make())
        }
        LoomScreenRegistry.registerScreen("settings.passcode_settings", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else {
                return nil
            }
            let installsForWallet = arguments.native("installsForWallet", as: Bool.self) ?? false
            return LoomScreenConfiguration(libraries: PasscodeSettingsLoomLibrary.make(context: context, installsForWallet: installsForWallet))
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("passcode.coldstart") == nil
            || LoomScreenRegistry.entry("settings.passcode") == nil
            || LoomScreenRegistry.entry("settings.passcode_settings") == nil {
            register()
        }
    }
}
