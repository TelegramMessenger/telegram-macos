import PhoneInputComponents
import InputDataUI
import TGUIKit
import Cocoa

public enum AuthLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("auth.loading", bundle: .module)
        LoomScreenRegistry.registerScreen("auth.root", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: AuthSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: session.libraries,
                media: session.media,
                configure: { $0.bar = .init(height: 0) }
            )
        }
        LoomScreenRegistry.registerScreen("auth.code", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_CodeEntrySession.self) else {
                return nil
            }
            return LoomScreenConfiguration(libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.awaitingreset", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_AwaitingResetSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.signup", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_SignupSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                libraries: session.libraries,
                images: session.images,
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.hostedTextInputResponder = { [weak screen] in
                        guard let view = screen?.loomView else { return nil }
                        let firstIsEmpty = view.runtime.value(of: "first")?.text.isEmpty ?? true
                        return view.textInputResponder(id: firstIsEmpty ? "first" : "last")
                    }
                }
            )
        }
        LoomScreenRegistry.registerScreen("auth.password", bundle: .module) { environment, arguments in
            guard let session = arguments.native("session", as: Auth_PasswordEntrySession.self) else {
                return nil
            }
            return LoomScreenConfiguration(environment: AuthFieldLoomControl.environment(environment, fields: ["password"]), libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.emailsetup", bundle: .module) { environment, arguments in
            guard let session = arguments.native("session", as: Auth_EmailSetupSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(environment: AuthFieldLoomControl.environment(environment, fields: ["email"]), libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.phone", bundle: .module) { environment, arguments in
            guard let session = arguments.native("session", as: Auth_PhoneNumberSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(
                environment: AuthPhoneFieldLoomControl.environment(environment, fields: session.fields),
                libraries: session.libraries,
                layers: AuthLoomMedia.layers,
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.hostedTextInputResponder = { [weak screen, weak session] in
                        guard let session, let view = screen?.loomView else { return nil }
                        return view.textInputResponder(id: session.fields.preferredID)
                    }
                }
            )
        }
        LoomScreenRegistry.registerScreen("auth.email", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_EmailSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.word", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_WordSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(libraries: session.libraries, layers: AuthLoomMedia.layers)
        }
        LoomScreenRegistry.registerScreen("auth.qr", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: Auth_TokenSession.self) else {
                return nil
            }
            return LoomScreenConfiguration(libraries: session.libraries, layers: AuthLoomMedia.layers, images: session)
        }
    }
}
