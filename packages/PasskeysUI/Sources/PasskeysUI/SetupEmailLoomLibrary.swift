import Cocoa
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum SetupEmailLoomLibrary {
    public static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.loginEmail])
        libraries.implement("loginEmail.isValid") { args in
            .bool(isValidEmail(args.first?.text ?? ""))
        }
        libraries.implement("loginEmail.hasURLHostOrScheme") { args in
            guard let url = URL(string: args.first?.text ?? "") else { return .bool(false) }
            return .bool(url.host != nil || url.scheme != nil)
        }

        libraries.implementSource("loginEmail.sendCode") { args, call, update in
            guard args.count == 2, let attempt = args[0].asInt, attempt > 0 else {
                update(.null)
                return {}
            }
            let email = args[1].text
            guard !email.isEmpty else {
                update(.null)
                return {}
            }
            let targetWindow = window(call, context: context)
            var settled = false
            func publish(_ value: Value) {
                guard !settled else { return }
                settled = true
                update(value)
            }
            let signal = sendLoginEmailChangeCode(account: context.account, email: email)
                |> deliverOnMainQueue
                |> afterDisposed {
                    DispatchQueue.main.async {
                        publish(.record(["attempt": .int(attempt), "status": .string("cancelled")]))
                    }
                }
            let disposable = showModalProgress(signal: signal, for: targetWindow).start(next: { data in
                publish(.record([
                    "attempt": .int(attempt),
                    "status": .string("sent"),
                    "email": .string(data.email),
                    "length": .int(Int(data.length)),
                ]))
            }, error: { error in
                let status: String
                switch error {
                case .limitExceeded:
                    status = "limitExceeded"
                case .generic, .codeExpired:
                    status = "generic"
                case .timeout:
                    status = "timeout"
                case .invalidEmail:
                    status = "invalidEmail"
                case .emailNotAllowed:
                    status = "emailNotAllowed"
                }
                publish(.record(["attempt": .int(attempt), "status": .string(status)]))
            }, completed: {
                publish(.record(["attempt": .int(attempt), "status": .string("generic")]))
            })
            return {
                settled = true
                disposable.dispose()
            }
        }

        libraries.implementSource("loginEmail.verifyCode") { args, call, update in
            guard args.count == 1, let attempt = args[0].asInt, attempt > 0 else {
                update(.null)
                return {}
            }
            let code = (call.origin as? LoomView)?.secretField("loginEmail.code").text ?? ""
            guard !code.isEmpty else {
                update(.null)
                return {}
            }
            let targetWindow = window(call, context: context)
            var settled = false
            func publish(_ value: Value) {
                guard !settled else { return }
                settled = true
                update(value)
            }
            let signal = verifyLoginEmailChange(account: context.account, code: .emailCode(code))
                |> deliverOnMainQueue
                |> afterDisposed {
                    DispatchQueue.main.async {
                        publish(.record(["attempt": .int(attempt), "status": .string("cancelled")]))
                    }
                }
            let disposable = showModalProgress(signal: signal, for: targetWindow).start(error: { error in
                let status: String
                switch error {
                case .limitExceeded:
                    status = "limitExceeded"
                case .invalidCode:
                    status = "invalidCode"
                case .generic:
                    status = "generic"
                case .codeExpired:
                    status = "codeExpired"
                case .timeout:
                    status = "timeout"
                case .invalidEmailToken:
                    status = "invalidEmailToken"
                case .emailNotAllowed:
                    status = "emailNotAllowed"
                }
                publish(.record(["attempt": .int(attempt), "status": .string(status)]))
            }, completed: {
                publish(.record(["attempt": .int(attempt), "status": .string("verified")]))
            })
            return {
                settled = true
                disposable.dispose()
            }
        }

        libraries.implementAction("loginEmail.trackCodeScreen") { _, call in
            guard let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view),
                  screen.analyticsScreen != .settingsPrivacyLoginEmailCode else { return }
            screen.analyticsScreen = .settingsPrivacyLoginEmailCode
            Analytics.shared.screens.show(ObjectIdentifier(screen), screen: .settingsPrivacyLoginEmailCode)
        }
        return libraries
    }

    private static func window(_ call: LoomCall, context: any AccountContextProtocol) -> Window {
        ((call.origin as? NSView)?.window as? Window) ?? context.window
    }
}
