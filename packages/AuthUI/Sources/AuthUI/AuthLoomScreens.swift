import InputDataUI
import TelegramContext

public enum AuthLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("auth.terms", bundle: .module)
        func bind(_ controller: AnyObject, _ arguments: LoomScreenArguments) {
            if let backend = arguments.native("backend", as: AnyObject.self) {
                _ = (controller as? LoomScreenController)?.hostObject("auth") { backend }
            }
        }
        func registerMediaStep(_ id: String, field: String? = nil) {
            LoomScreenRegistry.registerScreen(id, bundle: .module) { environment, arguments in
                LoomScreenConfiguration(
                    environment: field.map { AuthFieldLoomControl.environment(environment, fields: [$0]) },
                    layers: AuthLoomMedia.layers,
                    configure: { bind($0, arguments) }
                )
            }
        }

        LoomScreenRegistry.registerScreen("auth.loginwidget", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let data = args.native("data", as: LoginWidgetData.self) else { return nil }
            let binding = LoginWidgetBinding(data: data)
            let state = LoginWidgetBinding.initialState(context: context, data: data, reportsResult: args.native("reportsResult") ?? false)
            return LoomScreenConfiguration(state: state, configure: { controller in
                _ = (controller as? LoomScreenController)?.hostObject("loginWidget") { binding }
            })
        }
        LoomScreenRegistry.register("auth.loading", bundle: .module)
        LoomScreenRegistry.registerScreen("auth.root", bundle: .module) { _, arguments in
            guard let host = arguments.native("host", as: AuthStepsHost.self) else { return nil }
            return LoomScreenConfiguration(media: host.media, configure: { controller in
                (controller as? LoomScreenController)?.barHeight = 0
                bind(controller, arguments)
            })
        }
        registerMediaStep("auth.code")
        registerMediaStep("auth.awaitingreset")
        registerMediaStep("auth.password", field: "password")
        registerMediaStep("auth.emailsetup", field: "email")
        registerMediaStep("auth.email")
        registerMediaStep("auth.word")
        LoomScreenRegistry.registerScreen("auth.qr", bundle: .module) { _, arguments in
            guard let host = arguments.native("host", as: AuthStepsHost.self) else { return nil }
            return LoomScreenConfiguration(layers: AuthLoomMedia.layers, images: host.qrImages, configure: { bind($0, arguments) })
        }
        LoomScreenRegistry.registerScreen("auth.signup", bundle: .module) { _, arguments in
            guard let host = arguments.native("host", as: AuthStepsHost.self) else { return nil }
            return LoomScreenConfiguration(images: host.signupPhotos.images, configure: { controller in
                bind(controller, arguments)
                guard let screen = controller as? LoomScreenController else { return }
                screen.hostedTextInputResponder = { [weak screen] in
                    guard let view = screen?.loomView else { return nil }
                    let firstIsEmpty = view.runtime.value(of: "first")?.text.isEmpty ?? true
                    return view.textInputResponder(id: firstIsEmpty ? "first" : "last")
                }
            })
        }
        LoomScreenRegistry.registerScreen("auth.phone", bundle: .module) { environment, arguments in
            guard let host = arguments.native("host", as: AuthStepsHost.self) else { return nil }
            return LoomScreenConfiguration(
                environment: AuthPhoneFieldLoomControl.environment(environment, fields: host.fields),
                layers: AuthLoomMedia.layers,
                configure: { controller in
                    bind(controller, arguments)
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.hostedTextInputResponder = { [weak screen, weak host] in
                        guard let host, let view = screen?.loomView else { return nil }
                        return view.textInputResponder(id: host.fields.preferredID)
                    }
                }
            )
        }
    }
}
