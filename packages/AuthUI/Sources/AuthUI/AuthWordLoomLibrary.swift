import Cocoa
import SwiftSignalKit
import TelegramCore
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_WordSession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var errorRevision = 0
        var locked = false
        var startsWith: String?
        let secret = LoomSecretField()
        var takeNext: ((String) -> Void)?
        var takeError: (() -> Void)?
        var makeError: ((AuthorizationCodeVerificationError) -> Void)?
        var takeResend: (() -> Void)?
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authWord.state") { _, call, update in
            (call.origin as? LoomView)?.bindSecretField("authWord.word", inputs.secret)
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        inputs.secret.onSubmit = { [weak inputs] word in
            guard let inputs, !inputs.locked, !word.isEmpty else { return }
            inputs.takeNext?(word)
        }
        libraries.implementAction("authWord.submit") { _, _ in
            inputs.secret.submit()
        }
        libraries.implementAction("authWord.edited") { _, _ in
            let word = inputs.secret.text
            if let startsWith = inputs.startsWith, !startsWith.isEmpty, !word.isEmpty, !word.hasPrefix(startsWith) {
                inputs.makeError?(.invalidCode)
            } else {
                inputs.takeError?()
            }
        }
        libraries.implementAction("authWord.resend") { _, _ in
            inputs.takeResend?()
        }
        self.libraries = libraries
    }

    public func update(locked: Bool, error: AuthorizationCodeVerificationError?, phonenumber: String, timeout: Int32?, codeType: SentAuthorizationCodeType, nextType: AuthorizationCodeNextType?, takeNext: @escaping (String) -> Void, takeError: @escaping () -> Void, makeError: @escaping (AuthorizationCodeVerificationError) -> Void, takeReset: @escaping () -> Void, takeResend: @escaping () -> Void, takeNextType: @escaping () -> Void) {
        inputs.takeNext = takeNext
        inputs.takeError = takeError
        inputs.makeError = makeError
        inputs.takeResend = takeResend
        let kind: String?
        let startsWith: String?
        switch codeType {
        case let .phrase(value):
            kind = "phrase"
            startsWith = value
        case let .word(value):
            kind = "word"
            startsWith = value
        default:
            kind = nil
            startsWith = nil
        }
        let errorCode: String
        switch error {
        case .limitExceeded: errorCode = "limitExceeded"
        case .invalidCode: errorCode = "invalidCode"
        case .generic: errorCode = "generic"
        case .codeExpired: errorCode = "codeExpired"
        case .invalidEmailToken: errorCode = "invalidEmailToken"
        case .invalidEmailAddress: errorCode = "invalidEmailAddress"
        case nil: errorCode = ""
        }
        if error != nil {
            inputs.errorRevision += 1
        }
        inputs.locked = locked
        inputs.startsWith = startsWith
        inputs.state.set(.record([
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": .string(errorCode),
            "errorRevision": .int(inputs.errorRevision),
            "kind": kind.map(Value.string) ?? .null,
            "startsWith": startsWith.map(Value.string) ?? .null,
            "number": .string(phonenumber),
        ]))
    }
}
