import LoomCore
import TelegramContext
import InputDataUI

public enum SessionsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("sessions.websites", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("sessions.renamedevice", bundle: .module)
        LoomScreenRegistry.register("settings.sessions", bundle: .module)
        LoomScreenRegistry.register("sessions.restricted", bundle: .module) { context, _ in settingsConfirmations(context.window) }
        LoomScreenRegistry.register("sessions.session", bundle: .module) { context, arguments in
            arguments.state["current"] == .bool(true) ? LoomLibraries() : settingsConfirmations(context.window)
        }
    }
}
