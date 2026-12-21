import InputDataUI

public enum PrivateCallScreenLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("call.peer", bundle: .module) { _, arguments in
            arguments.native("media", as: PeerCallMedia.self)?.make()
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("call.peer") == nil {
            register()
        }
    }
}
