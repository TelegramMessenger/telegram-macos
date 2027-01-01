import Foundation
import LoomApp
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
        case .sendLoginEmailCode(let inputEmail):
            complete(call, sendLoginEmailChangeCode(account: engine.account, email: inputEmail) |> take(1), value: {
                .record(["email": .string($0.email), "length": .integer($0.length)])
            }, error: { $0 == .codeExpired ? "generic" : String(describing: $0) })
        case .verifyLoginEmail(let inputField):
            let typed = hooks.secretText(inputField, call)
            guard let code = typed, !code.isEmpty else { return call.fail(typed == nil ? "generic" : "empty") }
            complete(call, verifyLoginEmailChange(account: engine.account, code: .emailCode(code)), error: { String(describing: $0) })
        case .nextResetCode(let inputPhone, let inputHash): complete(call, engine.auth.requestNextCancelAccountResetOption(phoneNumber: inputPhone, phoneCodeHash: inputHash) |> take(1), value: {
                Self.resetCodeRecord($0, now: Date().timeIntervalSince1970)
            })
        case .cancelReset(let inputHash, let inputField):
            guard let code = hooks.secretText(inputField, call)?.filter({ $0.isASCII && $0.isNumber }), !code.isEmpty else { return call.fail("generic") }
            complete(call, engine.auth.requestCancelAccountReset(phoneCodeHash: inputHash, phoneCode: code), error: { $0 == .codeExpired ? "expired" : String(describing: $0) })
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
