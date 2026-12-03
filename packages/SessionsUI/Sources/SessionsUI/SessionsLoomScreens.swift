import Foundation
import InputDataUI

public enum SessionsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("sessions.websites", bundle: .module) { context, _ in
            WebSessionsLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("sessions.renamedevice", bundle: .module)
        LoomScreenRegistry.register("settings.sessions", bundle: .module) { context, _ in
            RecentSessionsLoomLibrary.make(context: context)
        }
    }
}
