import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

public func signInContents(_ engine: TelegramEngineUnauthorized) -> Signal<UnauthorizedAccountStateContents, NoError> {
    engine.auth.state() |> map { state in
        guard case let .unauthorized(value)? = state else { return .empty }
        return value.contents
    }
}

extension LoomAppDataAccountBackend {
    func loginWrite(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        switch requestWrite.fields {
        case .sendLoginEmailCode(let inputEmail): complete(call, sendLoginEmailChangeCode(account: engine.account, email: inputEmail) |> take(1), value: { data in
                .record(["email": .string(data.email), "length": .integer(data.length)])
            }, error: { error in
                switch error {
                case .limitExceeded: return "limitExceeded"
                case .generic, .codeExpired: return "generic"
                case .timeout: return "timeout"
                case .invalidEmail: return "invalidEmail"
                case .emailNotAllowed: return "emailNotAllowed"
                }
            })
        case .verifyLoginEmail(let inputField):
            let code = hooks.secretText(inputField, call)
            guard !code.isEmpty else { return call.fail("empty") }
            complete(call, verifyLoginEmailChange(account: engine.account, code: .emailCode(code)), error: { error in
                switch error {
                case .limitExceeded: return "limitExceeded"
                case .invalidCode: return "invalidCode"
                case .generic: return "generic"
                case .codeExpired: return "codeExpired"
                case .timeout: return "timeout"
                case .invalidEmailToken: return "invalidEmailToken"
                case .emailNotAllowed: return "emailNotAllowed"
                }
            })
        case .nextResetCode(let inputPhone, let inputHash): complete(call, engine.auth.requestNextCancelAccountResetOption(phoneNumber: inputPhone, phoneCodeHash: inputHash) |> take(1), value: {
                Self.resetCodeRecord($0, now: Date().timeIntervalSince1970)
            })
        case .cancelReset(let inputHash, let inputField):
            let code = String(hooks.secretText(inputField, call).filter { $0.isASCII && $0.isNumber })
            complete(call, engine.auth.requestCancelAccountReset(phoneCodeHash: inputHash, phoneCode: code), error: { error in
                switch error {
                case .generic: return "generic"
                case .invalidCode: return "invalidCode"
                case .codeExpired: return "expired"
                case .limitExceeded: return "limitExceeded"
                }
            })
        default: call.fail("unsupported")
        }
    }
    public static func resetCodeRecord(_ data: CancelAccountResetData, now: Double) -> Value {
        let (length, type): (Value, String) = switch data.type {
        case let .sms(value): (.int(Int(value)), "sms")
        case let .call(value): (.int(Int(value)), "call")
        case let .otherSession(value): (.int(Int(value)), "otherSession")
        default: (.null, "other")
        }
        return [ "hash": .string(data.hash), "length": length, "type": .string(type),
            "next": data.nextType.map { .integer($0.rawValue) } ?? .null, "timeout": .optionalInt(data.timeout), "receivedAt": .double(now)]
    }
}
