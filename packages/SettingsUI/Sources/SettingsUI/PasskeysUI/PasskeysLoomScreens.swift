import LoomTelegramAPI
import LoomCore
import SwiftSignalKit
import InputDataUI
import TelegramContext
import TelegramCore

public enum PasskeysLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("passkeys.frozenaccount", bundle: .module)
        LoomScreenRegistry.register("passkeys.setup_email", bundle: .module)
        LoomScreenRegistry.register("passkeys.suspiciousrevoke", bundle: .module)
        if #available(macOS 12.0, *) {
            LoomScreenRegistry.registerScreen("settings.privacy.passkeys", bundle: .module, requiresAccount: true) { _, arguments in
                guard let context = arguments.context else { return nil }
                let items = Initial(arguments.native("passkeys", as: [TelegramPasskey].self) ?? [])
                let libraries = settingsConfirmations(context.window)
                return LoomScreenConfiguration(libraries: libraries, configure: { controller in
                    _ = (controller as? LoomScreenController)?.hostObject("passkeys.initial") { items }
                })
            }
        }
    }

    private final class Initial {
        let items: [TelegramPasskey]
        init(_ items: [TelegramPasskey]) { self.items = items }
    }

    public static func initial(_ call: LoomCall) -> [TelegramPasskey] {
        let initial: Initial? = call.ownerScreen?.hostObject("passkeys.initial")
        return initial?.items ?? []
    }

    public static func authorize(_ call: LoomCall, options: String) -> Signal<LoomPasskeyAuthorization, NoError> {
        guard #available(macOS 12.0, *), let screen = call.ownerScreen, let window = screen.window,
              let _: Initial = screen.hostObject("passkeys.initial") else { return .single(.failed) }
        return RegistrationAuthorization.authorize(options, in: window)
    }
}
