import AlertsUI
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

private final class TwoStepRequests {
    private var slots: [String: MetaDisposable] = [:]

    func set(_ name: String, _ disposable: Disposable) {
        let slot = slots[name] ?? MetaDisposable()
        slots[name] = slot
        slot.set(disposable)
    }

    deinit {
        for slot in slots.values {
            slot.dispose()
        }
    }
}

final class TwoStepSession {
    var password = ""
    var newPassword = ""

    func clear() {
        password = ""
        newPassword = ""
    }
}

enum TwoStepLoomLibrary {
    static let screens: Set<String> = ["settings.twostep", "settings.twostep.entry", "settings.twostep.reset"]

    static func screen(_ mode: TwoStepVerificationUnlockSettingsControllerMode) -> (state: [String: Value], analytics: String) {
        switch mode {
        case let .access(configuration):
            guard let configuration = configuration else {
                return ([:], "settings.privacy.two_step")
            }
            switch configuration {
            case let .notSet(pendingEmail):
                return (["config": record(set: false, pending: pendingEmail?.email)], pendingEmail != nil ? "settings.privacy.two_step.setup" : "settings.privacy.two_step")
            case let .set(hint, hasRecoveryEmail, hasSecureValues, pendingResetTimestamp):
                return (["config": record(set: true, hint: hint, hasRecoveryEmail: hasRecoveryEmail, hasSecureValues: hasSecureValues, resetAt: pendingResetTimestamp)], "settings.privacy.two_step.password")
            }
        }
    }

    static func record(_ configuration: TwoStepVerificationConfiguration) -> Value {
        switch configuration {
        case let .notSet(pendingEmail):
            return record(set: false, pending: pendingEmail)
        case let .set(hint, hasRecoveryEmail, _, hasSecureValues, pendingResetTimestamp):
            return record(set: true, hint: hint, hasRecoveryEmail: hasRecoveryEmail, hasSecureValues: hasSecureValues, resetAt: pendingResetTimestamp)
        }
    }

    private static func record(set: Bool, hint: String = "", hasRecoveryEmail: Bool = false, hasSecureValues: Bool = false, resetAt: Int32? = nil, pending: TwoStepVerificationPendingEmail? = nil) -> Value {
        .record([
            "ready": .bool(true),
            "set": .bool(set),
            "hint": .string(hint),
            "hasRecoveryEmail": .bool(hasRecoveryEmail),
            "hasSecureValues": .bool(hasSecureValues),
            "resetAt": .int(Int(resetAt ?? 0)),
            "pending": .bool(pending != nil),
            "pendingPattern": .string(pending?.pattern ?? ""),
            "pendingCodeLength": .int(Int(pending?.codeLength ?? 0)),
        ])
    }

    private static func update(_ result: UpdateTwoStepVerificationPasswordResult, session: TwoStepSession) -> Value {
        switch result {
        case let .password(password, pendingEmail):
            session.password = password
            session.newPassword = ""
            return .record(["error": .string(""), "updated": .bool(true), "pending": .bool(pendingEmail != nil), "codeLength": .int(Int(pendingEmail?.codeLength ?? 0))])
        case .none:
            return .record(["error": .string(""), "updated": .bool(false), "pending": .bool(false), "codeLength": .int(0)])
        }
    }

    private static func secret(_ call: LoomCall, _ name: String) -> String {
        (call.origin as? LoomView)?.secretField(name).text ?? ""
    }

    private static func update(_ error: UpdateTwoStepVerificationPasswordError) -> Value {
        switch error {
        case .generic:
            return .record(["error": .string("generic")])
        case .invalidEmail:
            return .record(["error": .string("invalidEmail")])
        }
    }

    private static func reset(_ result: RequestTwoStepPasswordResetResult) -> Value {
        func reply(_ name: String, _ at: Int32?) -> Value {
            var date = ""
            var fullDate = ""
            if let at = at {
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .medium
                formatter.timeZone = NSTimeZone.local
                date = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(at)))
                fullDate = stringForFullDate(timestamp: at)
            }
            return .record(["result": .string(name), "at": .int(Int(at ?? 0)), "date": .string(date), "fullDate": .string(fullDate)])
        }
        switch result {
        case .done:
            return reply("done", nil)
        case let .waitingForReset(resetAtTimestamp):
            return reply("waiting", resetAtTimestamp)
        case .declined:
            return reply("declined", nil)
        case let .error(reason):
            switch reason {
            case let .limitExceeded(retryAtTimestamp):
                return reply("limit", retryAtTimestamp)
            case .generic:
                return reply("error", nil)
            }
        }
    }

    static func make(context: any AccountContextProtocol, presentController: @escaping (ViewController, Bool, Bool) -> Void, session: TwoStepSession = TwoStepSession()) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let requests = TwoStepRequests()
        let engine = context.engine
        libraries.implementAction("twoStep.configuration") { args, call in
            let event = args[0].text
            requests.set("configuration", (engine.auth.twoStepVerificationConfiguration() |> deliverOnMainQueue).start(next: { configuration in
                call.send(event, [record(configuration)])
            }))
        }
        libraries.implementAction("twoStep.check") { args, call in
            let event = args[0].text
            let password = secret(call, "twoStep.password")
            let signal = engine.auth.requestTwoStepVerifiationSettings(password: password)
            |> mapToSignal { settings -> Signal<(TwoStepVerificationSettings, TwoStepVerificationPendingEmail?), AuthorizationPasswordVerificationError> in
                return engine.auth.twoStepVerificationConfiguration()
                |> castError(AuthorizationPasswordVerificationError.self)
                |> map { configuration in
                    var pendingEmail: TwoStepVerificationPendingEmail?
                    if case let .set(_, _, configurationPendingEmail, _, _) = configuration {
                        pendingEmail = configurationPendingEmail
                    }
                    return (settings, pendingEmail)
                }
            }
            requests.set("check", (signal |> deliverOnMainQueue).start(next: { settings, pendingEmail in
                session.password = password
                call.send(event, [.record(["error": .string(""), "email": .string(settings.email), "hasSecureValues": .bool(settings.secureSecret != nil), "pending": .bool(pendingEmail != nil), "pendingPattern": .string(pendingEmail?.pattern ?? ""), "pendingCodeLength": .int(Int(pendingEmail?.codeLength ?? 0))])])
            }, error: { error in
                let code: String
                switch error {
                case .limitExceeded:
                    code = "limitExceeded"
                case .invalidPassword:
                    code = "invalidPassword"
                case .generic:
                    code = "generic"
                }
                call.send(event, [.record(["error": .string(code)])])
            }))
        }
        libraries.implementAction("twoStep.confirmEmail") { args, call in
            let event = args[0].text
            requests.set("confirmEmail", (engine.auth.confirmTwoStepRecoveryEmail(code: args[1].text) |> deliverOnMainQueue).start(error: { error in
                let code: String
                switch error {
                case .invalidEmail:
                    code = "invalidEmail"
                case .invalidCode:
                    code = "invalidCode"
                case .expired:
                    code = "expired"
                case .flood:
                    code = "flood"
                case .generic:
                    code = "generic"
                }
                call.send(event, [.string(code)])
            }, completed: {
                call.send(event, [.string("")])
            }))
        }
        libraries.implementAction("twoStep.disable") { [weak context] args, call in
            let event = args[0].text
            context?.hasPassportSettings.set(.single(false))
            requests.set("disable", (engine.auth.updateTwoStepVerificationPassword(currentPassword: session.password, updatedPassword: .none) |> deliverOnMainQueue).start(next: { _ in
                session.clear()
                context?.resetTemporaryPwd()
                call.send(event, [.string("")])
            }, error: { _ in
                call.send(event, [.string("generic")])
            }))
        }
        libraries.implementAction("twoStep.abort") { args, call in
            let event = args[0].text
            requests.set("abort", (engine.auth.updateTwoStepVerificationPassword(currentPassword: nil, updatedPassword: .none) |> deliverOnMainQueue).start(next: { _ in
                session.clear()
                call.send(event, [.string("")])
            }, error: { _ in
                call.send(event, [.string("generic")])
            }))
        }
        libraries.implementAction("twoStep.recoveryCode") { args, call in
            let event = args[0].text
            requests.set("recoveryCode", (engine.auth.requestTwoStepVerificationPasswordRecoveryCode() |> deliverOnMainQueue).start(next: { pattern in
                call.send(event, [.string(""), .string(pattern)])
            }, error: { _ in
                call.send(event, [.string("generic"), .string("")])
            }))
        }
        libraries.implementAction("twoStep.recover") { args, call in
            let event = args[0].text
            requests.set("recover", (engine.auth.performPasswordRecovery(code: args[1].text, updatedPassword: .none) |> deliverOnMainQueue).start(error: { error in
                let code: String
                switch error {
                case .invalidCode:
                    code = "invalidCode"
                case .expired:
                    code = "expired"
                case .limitExceeded:
                    code = "limitExceeded"
                case .generic:
                    code = "generic"
                }
                call.send(event, [.string(code)])
            }, completed: {
                session.clear()
                call.send(event, [.string("")])
            }))
        }
        libraries.implementAction("twoStep.reset") { [weak context] args, call in
            let event = args[0].text
            var signal = engine.auth.requestTwoStepPasswordReset()
            if args.count > 1, args[1].isTruthy, let window = context?.window {
                signal = showModalProgress(signal: signal, for: window)
            }
            requests.set("reset", (signal |> deliverOnMainQueue).start(next: { result in
                call.send(event, [reset(result)])
            }))
        }
        libraries.implementAction("twoStep.declineReset") { [weak context] args, call in
            let event = args[0].text
            requests.set("declineReset", (engine.auth.declineTwoStepPasswordReset() |> deliverOnMainQueue).start(completed: {
                guard let window = context?.window else {
                    return
                }
                requests.set("declineReset", showModalProgress(signal: engine.auth.twoStepVerificationConfiguration(), for: window).start(next: { configuration in
                    call.send(event, [record(configuration)])
                }))
            }))
        }
        libraries.implementAction("twoStep.forgetNew") { _, _ in
            session.newPassword = ""
        }
        libraries.implementAction("twoStep.holdPassword") { _, call in
            session.newPassword = secret(call, "twoStep.value")
        }
        libraries.implementAction("twoStep.matchPassword") { args, call in
            let event = args[0].text
            call.send(event, [.bool(secret(call, "twoStep.value") == session.newPassword)])
        }
        libraries.implementAction("twoStep.setPassword") { args, call in
            let event = args[0].text
            let current = args[1].isTruthy ? session.password : ""
            requests.set("setPassword", (engine.auth.updateTwoStepVerificationPassword(currentPassword: current.isEmpty ? nil : current, updatedPassword: .password(password: session.newPassword, hint: args[2].text, email: args[3].text)) |> deliverOnMainQueue).start(next: { result in
                call.send(event, [update(result, session: session)])
            }, error: { error in
                call.send(event, [update(error)])
            }))
        }
        libraries.implementAction("twoStep.setEmail") { args, call in
            let event = args[0].text
            requests.set("setEmail", (engine.auth.updateTwoStepVerificationEmail(currentPassword: session.password, updatedEmail: args[1].text) |> deliverOnMainQueue).start(next: { result in
                call.send(event, [update(result, session: session)])
            }, error: { error in
                call.send(event, [update(error)])
            }))
        }
        libraries.implementAction("twoStep.show") { [weak context] args, _ in
            guard let context = context, let environment = (context as? LoomUIContextProviding)?.loomUI, screens.contains(args[0].text) else {
                return
            }
            guard case let .record(state) = args[1] else {
                return
            }
            let title = args.count > 4 && args[4] != .null ? args[4].text : nil
            let meta: [String: Value] = args.count > 5 && args[5] != .null ? ["analytics": args[5]] : [:]
            guard let controller = LoomScreens.make(settingsLoomScreen(args[0].text), environment: environment, account: context, title: title, state: state.dictionary, libraries: make(context: context, presentController: presentController, session: session), meta: meta) else {
                return
            }
            presentController(controller, args[2].isTruthy, args.count > 3 ? args[3].isTruthy : true)
        }
        return libraries
    }
}
