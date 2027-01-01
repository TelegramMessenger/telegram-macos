import AppAnalytics
import BuildConfig
import Foundation
import InputDataUI
import LoomApp
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class PasscodeFormHost: LoomBoundLibrary, LoomAppDataHost {
    private let sharedContext: any SharedAccountContextProtocol, rootPath: String
    private let verification = PasscodeVerification()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.account as? any AccountContextProtocol else { return nil }
        sharedContext = context.sharedContext
        rootPath = (context.sharedContext.accountManager.basePath as NSString).deletingLastPathComponent
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        if request.operation == .measurePasscode {
            call.send("measured", [.int(PasscodeStrengthEstimator.level(call.secret("passcode.new") ?? ""))])
            return
        }
        guard let view = call.origin as? any LoomSecretFieldHost,
              let mode = PasscodeMode(id: view.value(of: "mode")?.asString, enabled: view.value(of: "enabled")?.isTruthy == true) else { return }
        switch request.fields {
        case let .checkNewPasscode(event, walletResetConfirmed): checkNew(event, walletResetConfirmed, call)
        case let .verifyCurrentPasscode(event): verifyCurrent(event, call)
        case let .applyPasscode(event, walletResetConfirmed): apply(event, walletResetConfirmed, mode, installsForWallet: view.value(of: "installsForWallet")?.isTruthy == true, call)
        default: break
        }
    }

    private func checkNew(_ event: String, _ walletResetConfirmed: Bool, _ call: LoomCall) {
        let code = call.secret("passcode.new") ?? "", again = call.secret("passcode.again") ?? ""
        call.send(event, [.bool(code.isEmpty), .bool(again.isEmpty), .bool(code != again), .bool(code == AppEncryptionParameters.defaultKey()), .bool(walletResetConfirmed)])
    }
    private func verifyCurrent(_ event: String, _ call: LoomCall) {
        let current = call.secret("passcode.current") ?? "", rootPath = self.rootPath
        if !verification.run({
            guard !current.isEmpty, current != AppEncryptionParameters.defaultKey() else { return false }
            let encryption = AppEncryptionParameters(path: rootPath); encryption.applyPasscode(current); return encryption.decrypt() != nil
        }, completion: { call.send(event, [.bool($0)]) }) { call.send(event, [.bool(false)]) }
    }
    private func apply(_ event: String, _ walletResetConfirmed: Bool, _ mode: PasscodeMode, installsForWallet: Bool, _ call: LoomCall) {
        guard let current = mode == .install ? "" : call.secret("passcode.current"), let replacement = mode == .install || mode == .change ? call.secret("passcode.new") : "" else { return call.send(event, ["failed", 0]) }
        let sharedContext = self.sharedContext, hooks = PasscodeCredentialHooks.shared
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
