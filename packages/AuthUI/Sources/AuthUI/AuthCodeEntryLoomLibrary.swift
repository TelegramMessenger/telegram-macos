import Cocoa
import SwiftSignalKit
import TelegramCore
import PhoneNumberUtils
import TelegramUtils
import LoomCore
import LoomTelegram
import LoomUI

public final class Auth_CodeEntrySession {
    private final class Inputs {
        let state = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        var record: [String: Value] = [:]
        var errorRevision = 0
        var length = 0
        var locked = false
        let secret = LoomSecretField()
        var pending = ""
        var takeEdit: (() -> Void)?
        var takeNext: ((String) -> Void)?
        var takeResend: (() -> Void)?
        var takeError: (() -> Void)?

        func publish() {
            guard !record.isEmpty else { return }
            state.set(.record(record))
        }

        func fill(_ digits: String) {
            guard digits.count == length else { return }
            secret.set(digits)
            secret.focus()
            if !locked { secret.submit() }
        }

        func flushPending() {
            guard !pending.isEmpty else { return }
            let digits = pending
            pending = ""
            fill(digits)
        }
    }

    let libraries: LoomLibraries
    private let inputs = Inputs()

    public init() {
        let libraries = LoomTelegramLibraries.registry()
        let inputs = self.inputs
        libraries.implementSource("authCode.state") { _, call, update in
            (call.origin as? LoomView)?.bindSecretField("authCode.code", inputs.secret)
            let disposable = (inputs.state.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { disposable.dispose() }
        }
        inputs.secret.onSubmit = { [weak inputs] code in
            inputs?.takeNext?(code)
        }
        inputs.secret.onAttach = { [weak inputs] in
            DispatchQueue.main.async { inputs?.flushPending() }
        }
        libraries.implementAction("authCode.submit") { _, _ in
            inputs.secret.submit()
        }
        libraries.implementAction("authCode.clear") { _, _ in
            inputs.secret.clear()
        }
        libraries.implementAction("authCode.edit") { _, _ in
            inputs.takeError?()
        }
        libraries.implementAction("authCode.changeNumber") { _, _ in
            inputs.takeEdit?()
        }
        libraries.implementAction("authCode.resend") { _, _ in
            inputs.takeResend?()
        }
        libraries.implementAction("authCode.openLink") { args, _ in
            LinkHooks.shared.openExternalLink(args.first?.text ?? "", false)
        }
        self.libraries = libraries
    }

    public func applyExternalLoginCode(_ code: String) {
        guard !inputs.record.isEmpty else { return }
        let digits = code.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count == inputs.length else { return }
        guard inputs.secret.isAttached else {
            inputs.pending = digits
            return
        }
        inputs.fill(digits)
    }

    public func update(locked: Bool, error: AuthorizationCodeVerificationError?, number: String, type: SentAuthorizationCodeType, timeout: Int32?, nextType: AuthorizationCodeNextType?, takeEdit: @escaping () -> Void, takeNext: @escaping (String) -> Void, takeResend: @escaping () -> Void, takeError: @escaping () -> Void) {
        inputs.takeEdit = takeEdit
        inputs.takeNext = takeNext
        inputs.takeResend = takeResend
        inputs.takeError = takeError
        let kind: String
        var length: Int32?
        var emailPattern: String?
        var fragmentUrl: String?
        switch type {
        case let .otherSession(value):
            kind = "otherSession"
            length = value
        case let .sms(value):
            kind = "sms"
            length = value
        case let .firebase(_, value):
            kind = "firebase"
            length = value
        case let .call(value):
            kind = "call"
            length = value
        case let .missedCall(_, value):
            kind = "missedCall"
            length = value
        case let .fragment(url, value):
            kind = "fragment"
            length = value
            fragmentUrl = url
        case let .email(pattern, value, _, _, _, _):
            kind = "email"
            length = value
            emailPattern = pattern
        case .flashCall:
            kind = "flashCall"
        case .emailSetupRequired:
            kind = "emailSetupRequired"
        case .word:
            kind = "word"
        case .phrase:
            kind = "phrase"
        }
        let errorKind: String?
        switch error {
        case .limitExceeded: errorKind = "limitExceeded"
        case .invalidCode: errorKind = "invalidCode"
        case .invalidEmailToken: errorKind = "invalidEmailToken"
        case .generic: errorKind = "generic"
        case .codeExpired: errorKind = "codeExpired"
        case .invalidEmailAddress: errorKind = "invalidEmailAddress"
        case nil: errorKind = nil
        }
        if error != nil {
            inputs.errorRevision += 1
        }
        inputs.length = Int(length ?? 0)
        inputs.locked = locked
        let next: String?
        switch nextType {
        case .call: next = "call"
        case .sms: next = "sms"
        case .flashCall: next = "flashCall"
        case .missedCall: next = "missedCall"
        case .fragment: next = "fragment"
        case nil: next = nil
        }
        inputs.record = [
            "ready": .bool(true),
            "locked": .bool(locked),
            "error": errorKind.map(Value.string) ?? .null,
            "errorRevision": .int(inputs.errorRevision),
            "kind": .string(kind),
            "length": length.map { .int(Int($0)) } ?? .null,
            "number": .string(formatPhoneNumber(number)),
            "emailPattern": emailPattern.map(Value.string) ?? .null,
            "fragmentUrl": fragmentUrl.map(Value.string) ?? .null,
            "nextType": next.map(Value.string) ?? .null,
            "countdownStart": .double(timeout == nil ? 0 : Date().timeIntervalSince1970),
            "timeout": timeout.map { .int(Int($0)) } ?? .null,
        ]
        inputs.publish()
    }
}
