import AppAnalytics
import BuildConfig
import Foundation
import InputDataUI
import LoomCore
import FoundationUtils; import TelegramTheme
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum PasscodeLoomScreens {
    public typealias FormHooks = (checkNew: (String, Bool, LoomCall) -> Void, verifyCurrent: (String, LoomCall) -> Void, apply: (String, Bool, LoomCall) -> Void)
    public static func measure(_ call: LoomCall) -> Int {
        PasscodeStrengthEstimator.level((call.origin as? LoomView)?.secretField("passcode.new").text ?? "")
    }
    public static func form(_ call: LoomCall) -> FormHooks? {
        guard let screen = call.ownerScreen, let context = screen.account as? any AccountContextProtocol, let runtime = (call.origin as? LoomView)?.runtime,
              let mode = PasscodeMode(id: runtime.value(of: "mode")?.asString, enabled: runtime.value(of: "enabled")?.isTruthy == true) else { return nil }
        let host = screen.hostObject("passcode") { PasscodeFormHost(sharedContext: context.sharedContext, mode: mode, installsForWallet: runtime.value(of: "installsForWallet")?.isTruthy == true) }
        return (host.checkNew, host.verifyCurrent, host.apply)
    }
}

private final class PasscodeFormHost {
    private let sharedContext: any SharedAccountContextProtocol, mode: PasscodeMode, installsForWallet: Bool, rootPath: String
    private let verification = PasscodeVerification()
    init(sharedContext: any SharedAccountContextProtocol, mode: PasscodeMode, installsForWallet: Bool) {
        (self.sharedContext, self.mode, self.installsForWallet) = (sharedContext, mode, installsForWallet)
        self.rootPath = (sharedContext.accountManager.basePath as NSString).deletingLastPathComponent
    }
    private func secret(_ call: LoomCall, _ name: String) -> String { (call.origin as? LoomView)?.secretField(name).text ?? "" }
    func checkNew(_ event: String, _ walletResetConfirmed: Bool, _ call: LoomCall) {
        let code = secret(call, "passcode.new"), again = secret(call, "passcode.again")
        call.send(event, [.bool(code.isEmpty), .bool(again.isEmpty), .bool(code != again), .bool(code == AppEncryptionParameters.defaultKey()), .bool(walletResetConfirmed)])
    }
    func verifyCurrent(_ event: String, _ call: LoomCall) {
        let current = secret(call, "passcode.current"), rootPath = self.rootPath
        if !verification.run({
            guard !current.isEmpty, current != AppEncryptionParameters.defaultKey() else { return false }
            let encryption = AppEncryptionParameters(path: rootPath); encryption.applyPasscode(current); return encryption.decrypt() != nil
        }, completion: { call.send(event, [.bool($0)]) }) { call.send(event, [.bool(false)]) }
    }
    func apply(_ event: String, _ walletResetConfirmed: Bool, _ call: LoomCall) {
        let current = secret(call, "passcode.current"), replacement = secret(call, "passcode.new"), hooks = PasscodeCredentialHooks.shared
        let sharedContext = self.sharedContext, mode = self.mode, installsForWallet = self.installsForWallet
        let operation: (@escaping PasscodeCredentialSyncCompletion) -> Void = switch mode {
        case .install: { hooks.passcodeInstalled(replacement, $0) }
        case .change: { hooks.passcodeChanged(current, replacement, $0) }
        case .disable: { hooks.passcodeDisabled(current, $0) }
        case let .walletProtection(enabled): { hooks.setWalletProtection(enabled, current, $0) }
        case let .walletBiometrics(enabled): { hooks.setWalletBiometrics(enabled, current, $0) }
        }
        let commit: (@escaping () -> Void) -> Void = { done in
            let disabling = mode == .disable
            sharedContext.appEncryptionValue.applyPasscode(disabling ? AppEncryptionParameters.defaultKey() : replacement)
            let challenge: PostboxAccessChallengeData = disabling ? .none : .plaintextPassword(value: "")
            _ = (sharedContext.accountManager.transaction { $0.setAccessChallengeData(challenge) } |> deliverOnMainQueue).start(completed: {
                if mode == .install { Analytics.shared.send(AnalyticsEvents.settingsChange(.privacyPasscode(.enabled))) }
                else if mode == .disable { Analytics.shared.send(AnalyticsEvents.settingsChange(.privacyPasscode(.disabled))) }
                done()
            })
        }
        let complete: PasscodeCredentialSyncCompletion = { result in
            Queue.mainQueue().async {
                switch result {
                case let .failure(error):
                    let (status, seconds): (String, Int) = switch error {
                    case .invalidCode: ("invalidCode", 0) case let .cooldown(s): ("cooldown", s) case .failed: ("failed", 0)
                    case .recoveryRequired: ("recoveryRequired", 0) case .walletPasscodeWithoutDatabasePasscode: ("earlierWalletPasscode", 0)
                    case .walletPasscodeMismatch: ("differentWalletPasscode", 0)
                    }
                    call.send(event, [.string(status), .int(seconds)])
                case .success:
                    switch mode {
                    case .install where installsForWallet:
                        hooks.setWalletProtection(true, replacement) { protection in
                            Queue.mainQueue().async {
                                let status = (try? protection.get()) == nil ? "installedWithoutWalletProtection" : "saved"
                                commit { call.send(event, [.string(status), .int(0)]) }
                            }
                        }
                    case .install, .change, .disable: commit { call.send(event, [.string("saved"), .int(0)]) }
                    case .walletProtection, .walletBiometrics: call.send(event, [.string("saved"), .int(0)])
                    }
                }
            }
        }
        if walletResetConfirmed { hooks.retryAfterWalletProtectionReset(current: mode == .install ? nil : current, operation: operation, completion: complete) }
        else { operation(complete) }
    }
}
