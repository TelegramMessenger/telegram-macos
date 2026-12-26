import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

package protocol LoomPasswordRequests {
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
    package func twoStepVerificationSettings(password: String) -> Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> {
        requestTwoStepVerifiationSettings(password: password) |> map { ($0.email, $0.secureSecret != nil) }
    }
}

public final class LoomPasswordFlow {
    public final class Credentials {
        var current = ""
        package var proposed = ""
        public init() {}
        func clear() { (current, proposed) = ("", "") }
    }
    private let credentials: Credentials
    private let requests = DisposableDict<LoomAppDataAction>()
    public init(_ credentials: Credentials) { self.credentials = credentials }
    deinit { requests.dispose() }
    static func email(_ value: TwoStepVerificationPendingEmail?) -> Value {
        guard let value else { return .null }
        return ["pattern": .string(value.pattern), "codeLength": value.codeLength.map { .int(Int($0)) } ?? .null]
    }
    static func recoveryEmailUpdate(_ email: String, changesPassword: Bool) -> String? {
        changesPassword && email.isEmpty ? nil : email
    }
    static func configuration(_ value: TwoStepVerificationConfiguration) -> Value {
        switch value {
        case let .notSet(pending): return ["set": false, "pendingEmail": email(pending)]
        case let .set(hint, recovery, _, secure, reset): return ["set": true, "hint": .string(hint), "hasRecoveryEmail": .bool(recovery),
                    "hasSecureValues": .bool(secure), "resetAt": reset.map { .int(Int($0)) } ?? .null]
        }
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
    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ engine: TelegramEngine, _ secret: (String, LoomCall) -> String) { perform(requestAction, call, engine.auth, secret) }
    package func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ auth: any LoomPasswordRequests, _ secret: (String, LoomCall) -> String) {
        let action = requestAction.operation
        let credentials = credentials, event: String
        switch requestAction.fields {
        case .twoStepMatchPassword(let name), .twoStepConfiguration(let name), .twoStepDeclineReset(let name), .twoStepCheck(let name), .twoStepConfirmEmail(let name, _), .twoStepDisable(let name), .twoStepAbort(let name), .twoStepRecoveryCode(let name), .twoStepRecover(let name, _), .twoStepReset(let name), .twoStepSetPassword(let name, _, _, _), .twoStepSetEmail(let name, _): event = name
        default: event = ""
        }
        func reply(_ value: Value) { call.send(event, [value]) }
        func run<T, E>(_ request: Signal<T, E>, next: @escaping (T) -> Void = { _ in }, error: @escaping (E) -> Void = { _ in }, completed: @escaping () -> Void = {}) {
            requests.set((request |> deliverOnMainQueue).start(next: next, error: error, completed: completed), forKey: action)
        }
        func update(_ signal: Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError>) {
            run(signal, next: { result in
                switch result {
                case let .password(password, pending): (credentials.current, credentials.proposed) = (password, "")
                    reply(["error": "", "result": "password", "pendingEmail": Self.email(pending)])
                case .none: reply(["error": "", "result": "none"])
                }
            }, error: { failure in
                switch failure {
                case .invalidEmail: reply(["error": "invalidEmail"])
                case .generic: reply(["error": "generic"])
                }
            })
        }
        switch requestAction.fields {
        case .twoStepForgetNew: credentials.proposed = ""
        case .twoStepHoldPassword: credentials.proposed = secret("twoStep.value", call)
        case .twoStepMatchPassword: reply(.bool(credentials.proposed == secret("twoStep.value", call)))
        case .twoStepConfiguration, .twoStepDeclineReset:
            let read = auth.twoStepVerificationConfiguration()
            let signal = action == .twoStepConfiguration ? read : (auth.declineTwoStepPasswordReset() |> map { _ -> TwoStepVerificationConfiguration in } |> then(read))
            run(signal, next: { reply(Self.configuration($0)) })
        case .twoStepCheck:
            let password = secret("twoStep.password", call), check = auth.twoStepVerificationSettings(password: password)
            |> mapToSignal { settings -> Signal<Value, AuthorizationPasswordVerificationError> in
                auth.twoStepVerificationConfiguration() |> castError(AuthorizationPasswordVerificationError.self) |> map { config in
                    var pending: Value = .null
                    if case let .set(_, _, email, _, _) = config { pending = Self.email(email) }
                    return ["error": "", "email": .string(settings.email), "hasSecureValues": .bool(settings.hasSecureValues), "pendingEmail": pending]
                }
            }
            run(check, next: { result in
                credentials.current = password
                reply(result)
            }, error: { failure in
                switch failure {
                case .invalidPassword: reply(["error": "invalidPassword"])
                case .limitExceeded: reply(["error": "limitExceeded"])
                case .generic: reply(["error": "generic"])
                }
            })
        case .twoStepConfirmEmail(_, let inputCode): run(auth.confirmTwoStepRecoveryEmail(code: inputCode), error: { failure in
                switch failure {
                case .invalidEmail: reply("invalidEmail")
                case .invalidCode: reply("invalidCode")
                case .expired: reply("expired")
                case .flood: reply("flood")
                case .generic: reply("generic")
                }
            }, completed: { reply("") })
        case .twoStepDisable, .twoStepAbort:
            let password = action == .twoStepDisable ? credentials.current : nil
            run(auth.updateTwoStepVerificationPassword(currentPassword: password, updatedPassword: .none), next: { _ in
                credentials.clear()
                reply("")
            }, error: { _ in reply("generic") })
        case .twoStepRecoveryCode:
            run(auth.requestTwoStepVerificationPasswordRecoveryCode(), next: { call.send(event, ["", .string($0)]) }, error: { call.send(event, [$0 == .limitExceeded ? "limitExceeded" : "generic", ""]) })
        case .twoStepRecover(_, let inputCode): run(auth.performPasswordRecovery(code: inputCode, updatedPassword: .none), error: { failure in
                switch failure {
                case .invalidCode: reply("invalidCode")
                case .expired: reply("expired")
                case .limitExceeded: reply("limitExceeded")
                case .generic: reply("generic")
                }
            }, completed: { credentials.clear(); reply("") })
        case .twoStepReset: run(auth.requestTwoStepPasswordReset(), next: { reply(Self.reset($0)) })
        case .twoStepSetPassword(_, let inputUsesCurrent, let inputHint, let inputEmail):
            let current = inputUsesCurrent && !credentials.current.isEmpty ? credentials.current : nil
            update(auth.updateTwoStepVerificationPassword(currentPassword: current, updatedPassword: .password(password: credentials.proposed, hint: inputHint, email: Self.recoveryEmailUpdate(inputEmail, changesPassword: inputUsesCurrent))))
        case .twoStepSetEmail(_, let inputEmail): update(auth.updateTwoStepVerificationEmail(currentPassword: credentials.current, updatedEmail: inputEmail))
        default: break
        }
    }
}
