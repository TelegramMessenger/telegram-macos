import InputDataUI

public enum PrivateCallScreenLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("call.peer", bundle: .module) { _, arguments in
            guard let library = arguments.native("library", as: PeerCallSurfaceLibrary.self) else {
                return nil
            }
            let scope = library.make()
            return LoomScreenConfiguration(libraries: scope.libraries, media: scope.media, layers: scope.layers, images: scope.images)
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("call.peer") == nil {
            register()
        }
    }
}
