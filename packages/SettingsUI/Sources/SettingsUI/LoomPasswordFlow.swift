import InputDataUI
import LoomApp
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramCore

protocol LoomPasswordRequests {
    func twoStepVerificationConfiguration() -> Signal<TwoStepVerificationConfiguration, NoError>
    func twoStepVerificationSettings(password: String) -> Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError>
    func updateTwoStepVerificationPassword(currentPassword: String?, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError>
    func updateTwoStepVerificationEmail(currentPassword: String, updatedEmail: String) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError>
    func confirmTwoStepRecoveryEmail(code: String) -> Signal<Never, ConfirmTwoStepRecoveryEmailError>
    func requestTwoStepVerificationPasswordRecoveryCode() -> Signal<String, RequestTwoStepVerificationPasswordRecoveryCodeError>
    func performPasswordRecovery(code: String, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<RecoveredAccountData, PasswordRecoveryError>
    func requestTwoStepPasswordReset() -> Signal<RequestTwoStepPasswordResetResult, NoError>
    func declineTwoStepPasswordReset() -> Signal<Never, NoError>
}

extension TelegramEngine.Auth: LoomPasswordRequests {
    func twoStepVerificationSettings(password: String) -> Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> {
        requestTwoStepVerifiationSettings(password: password) |> map { ($0.email, $0.secureSecret != nil) }
    }
}

final class LoomPasswordFlow: LoomAppDataHost {
    final class Credentials {
        var current = "", proposed = ""
        func clear() { (current, proposed) = ("", "") }
    }
    let credentials: Credentials
    private let auth: any LoomPasswordRequests, secret: (String, LoomCall) -> String?
    private let requests = DisposableDict<LoomAppDataAction>()
    init(_ auth: any LoomPasswordRequests, _ credentials: Credentials = Credentials(), secret: @escaping (String, LoomCall) -> String? = { $1.secret($0) }) {
        (self.auth, self.credentials, self.secret) = (auth, credentials, secret)
    }
    deinit { requests.dispose() }
    static func email(_ value: TwoStepVerificationPendingEmail?) -> Value {
        guard let value else { return .null }
        return ["pattern": .string(value.pattern), "codeLength": value.codeLength.map { .int(Int($0)) } ?? .null]
    }
    static func recoveryEmailUpdate(_ email: String, changesPassword: Bool) -> String? {
        changesPassword && email.isEmpty ? nil : email
    }
    static func reset(_ result: RequestTwoStepPasswordResetResult) -> Value {
        func reply(_ name: String, _ at: Int32? = nil) -> Value { ["result": .string(name), "at": .int(Int(at ?? 0))] }
        switch result {
        case .done: return reply("done")
        case let .waitingForReset(at): return reply("waiting", at)
        case .declined: return reply("declined")
        case let .error(.limitExceeded(at)): return reply("limit", at)
        case .error(.generic): return reply("error")
        }
    }
    func perform(_ requestAction: LoomActionRequest, call: LoomCall) {
        let action = requestAction.operation, auth = auth, credentials = credentials
        func reply(_ event: String, _ values: Value...) { call.send(event, values) }
        func run<T, E>(_ request: Signal<T, E>, next: @escaping (T) -> Void = { _ in }, error: @escaping (E) -> Void = { _ in }, completed: @escaping () -> Void = {}) {
            requests.set((request |> deliverOnMainQueue).start(next: next, error: error, completed: completed), forKey: action)
        }
        func update(_ event: String, _ signal: Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError>) {
            run(signal, next: { result in
                guard case let .password(password, pending) = result else { return reply(event, ["error": "", "result": "none"]) }
                (credentials.current, credentials.proposed) = (password, "")
                reply(event, ["error": "", "result": "password", "pendingEmail": Self.email(pending)])
            }, error: { reply(event, ["error": $0 == .invalidEmail ? "invalidEmail" : "generic"]) })
        }
        switch requestAction.fields {
        case .twoStepForgetNew: credentials.proposed = ""
        case .twoStepHoldPassword: credentials.proposed = secret("twoStep.value", call) ?? ""
        case .twoStepMatchPassword(let event): reply(event, .bool(!credentials.proposed.isEmpty && credentials.proposed == secret("twoStep.value", call)))
        case .twoStepConfiguration(let event), .twoStepDeclineReset(let event):
            let read = auth.twoStepVerificationConfiguration()
            let signal = action == .twoStepConfiguration ? read : (auth.declineTwoStepPasswordReset() |> map { _ -> TwoStepVerificationConfiguration in } |> then(read))
            run(signal, next: { reply(event, TwoStepVeriticationAccessConfiguration(configuration: $0).record) })
        case .twoStepCheck(let event):
            guard let password = secret("twoStep.password", call), !password.isEmpty else { return reply(event, ["error": "generic"]) }
            let check = auth.twoStepVerificationSettings(password: password)
            |> mapToSignal { settings -> Signal<Value, AuthorizationPasswordVerificationError> in
                auth.twoStepVerificationConfiguration() |> castError(AuthorizationPasswordVerificationError.self) |> map { config in
                    var pending: Value = .null
                    if case let .set(_, _, email, _, _) = config { pending = Self.email(email) }
                    return ["error": "", "email": .string(settings.email), "hasSecureValues": .bool(settings.hasSecureValues), "pendingEmail": pending]
                }
            }
            run(check, next: { result in
                credentials.current = password
                reply(event, result)
            }, error: { failure in
                switch failure {
                case .invalidPassword: reply(event, ["error": "invalidPassword"])
                case .limitExceeded: reply(event, ["error": "limitExceeded"])
                case .generic: reply(event, ["error": "generic"])
                }
            })
        case .twoStepConfirmEmail(let event, let inputCode): run(auth.confirmTwoStepRecoveryEmail(code: inputCode), error: { failure in
                switch failure {
                case .invalidEmail: reply(event, "invalidEmail")
                case .invalidCode: reply(event, "invalidCode")
                case .expired: reply(event, "expired")
                case .flood: reply(event, "flood")
                case .generic: reply(event, "generic")
                }
            }, completed: { reply(event, "") })
        case .twoStepDisable(let event), .twoStepAbort(let event):
            let password = action == .twoStepDisable ? credentials.current : nil
            run(auth.updateTwoStepVerificationPassword(currentPassword: password, updatedPassword: .none), next: { _ in credentials.clear(); reply(event, "") }, error: { _ in reply(event, "generic") })
        case .twoStepRecoveryCode(let event):
            run(auth.requestTwoStepVerificationPasswordRecoveryCode(), next: { reply(event, "", .string($0)) }, error: { reply(event, $0 == .limitExceeded ? "limitExceeded" : "generic", "") })
        case .twoStepRecover(let event, let inputCode): run(auth.performPasswordRecovery(code: inputCode, updatedPassword: .none), error: { failure in
                switch failure {
                case .invalidCode: reply(event, "invalidCode")
                case .expired: reply(event, "expired")
                case .limitExceeded: reply(event, "limitExceeded")
                case .generic: reply(event, "generic")
                }
            }, completed: { credentials.clear(); reply(event, "") })
        case .twoStepReset(let event): run(auth.requestTwoStepPasswordReset(), next: { reply(event, Self.reset($0)) })
        case .twoStepSetPassword(let event, let inputUsesCurrent, let inputHint, let inputEmail):
            let current = inputUsesCurrent && !credentials.current.isEmpty ? credentials.current : nil
            update(event, auth.updateTwoStepVerificationPassword(currentPassword: current, updatedPassword: .password(password: credentials.proposed, hint: inputHint, email: Self.recoveryEmailUpdate(inputEmail, changesPassword: inputUsesCurrent))))
        case .twoStepSetEmail(let event, let inputEmail): update(event, auth.updateTwoStepVerificationEmail(currentPassword: credentials.current, updatedEmail: inputEmail))
        default: break
        }
    }
}
