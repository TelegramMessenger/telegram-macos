import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientSamplePasswords: LoomPasswordRequests {
    static let code = "12345"

    private(set) var password: String? = "sample"
    private(set) var hint = "the word sample"
    private(set) var email = "alex@example.com"
    private var pending = ""
    private var resetsAt: Int32?

    private var pendingEmail: TwoStepVerificationPendingEmail? { pending.isEmpty ? nil : TwoStepVerificationPendingEmail(pattern: Self.pattern(pending), codeLength: Int32(Self.code.count)) }

    private static func pattern(_ email: String) -> String { email.prefix(1) + "***" + email.drop { $0 != "@" } }

    func twoStepVerificationConfiguration() -> Signal<TwoStepVerificationConfiguration, NoError> {
        .single(password == nil ? .notSet(pendingEmail: pendingEmail) : .set(hint: hint, hasRecoveryEmail: !email.isEmpty, pendingEmail: pendingEmail, hasSecureValues: false, pendingResetTimestamp: resetsAt))
    }

    func twoStepVerificationSettings(password: String) -> Signal<(email: String, hasSecureValues: Bool), AuthorizationPasswordVerificationError> {
        password == self.password ? .single((email, false)) : .fail(.invalidPassword)
    }

    func updateTwoStepVerificationPassword(currentPassword: String?, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError> {
        guard currentPassword == password else { return .fail(.generic) }
        guard case let .password(new, newHint, newEmail) = updatedPassword else {
            (password, hint, email, pending, resetsAt) = (nil, "", "", "", nil)
            return .single(.none)
        }
        if let newEmail, !newEmail.isEmpty {
            guard newEmail.contains("@") else { return .fail(.invalidEmail) }
            pending = newEmail
        }
        (password, hint, resetsAt) = (new, newHint, nil)
        return .single(.password(password: new, pendingEmail: pendingEmail))
    }

    func updateTwoStepVerificationEmail(currentPassword: String, updatedEmail: String) -> Signal<UpdateTwoStepVerificationPasswordResult, UpdateTwoStepVerificationPasswordError> {
        guard currentPassword == password else { return .fail(.generic) }
        guard updatedEmail.contains("@") else { return .fail(.invalidEmail) }
        pending = updatedEmail
        return .single(.password(password: currentPassword, pendingEmail: pendingEmail))
    }

    func confirmTwoStepRecoveryEmail(code: String) -> Signal<Never, ConfirmTwoStepRecoveryEmailError> {
        guard code == Self.code, !pending.isEmpty else { return .fail(.invalidCode) }
        (email, pending) = (pending, "")
        return .complete()
    }

    func requestTwoStepVerificationPasswordRecoveryCode() -> Signal<String, RequestTwoStepVerificationPasswordRecoveryCodeError> { email.isEmpty ? .fail(.generic) : .single(Self.pattern(email)) }

    func performPasswordRecovery(code: String, updatedPassword: UpdatedTwoStepVerificationPassword) -> Signal<RecoveredAccountData, PasswordRecoveryError> {
        guard code == Self.code else { return .fail(.invalidCode) }
        (password, hint, email, pending, resetsAt) = (nil, "", "", "", nil)
        return .complete()
    }

    func requestTwoStepPasswordReset() -> Signal<RequestTwoStepPasswordResetResult, NoError> {
        let date = resetsAt ?? Int32(Date().timeIntervalSince1970) + 604_800
        resetsAt = date
        return .single(.waitingForReset(resetAtTimestamp: date))
    }

    func declineTwoStepPasswordReset() -> Signal<Never, NoError> {
        resetsAt = nil
        return .complete()
    }
}
