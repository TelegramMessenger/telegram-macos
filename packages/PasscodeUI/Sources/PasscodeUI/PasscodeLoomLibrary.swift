import AppAnalytics
import BuildConfig
import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

extension PasscodeMode {
    var loom: (id: String, title: String, analytics: AnalyticsScreen) {
        switch self {
        case .install:
            return ("install", "PasscodeController.Install.Title", .settingsPrivacyPasscodeSetup)
        case .change:
            return ("change", "PasscodeController.Change.Title", .settingsPrivacyPasscodeSetup)
        case .disable:
            return ("disable", "PasscodeController.Disable.Title", .settingsPrivacyPasscodeSetup)
        case .walletProtection:
            return ("walletProtection", "PasscodeController.WalletProtection.Title", .walletProtection)
        case .walletBiometrics:
            return ("walletBiometrics", "PasscodeController.WalletBiometrics.Title", .walletProtection)
        }
    }
}

public enum PasscodeLoomLibrary {
    public static func make() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.passcode])
        libraries.implementAction("passcode.measure") { _, call in
            call.send("measured", [.int(PasscodeStrength(passcode: secret(call, "passcode.new")).rawValue)])
        }
        return libraries
    }

    private static func secret(_ call: LoomCall, _ name: String) -> String {
        (call.origin as? LoomView)?.secretField(name).text ?? ""
    }

    static func make(context: any AccountContextProtocol, mode: PasscodeMode, installsForWallet: Bool) -> LoomLibraries {
        let libraries = make()
        let sharedContext = context.sharedContext
        let rootPath = (sharedContext.accountManager.basePath as NSString).deletingLastPathComponent
        let verification = PasscodeVerification()

        libraries.implementAction("passcode.checkNew") { args, call in
            let code = secret(call, "passcode.new")
            let again = secret(call, "passcode.again")
            let mismatch = !code.isEmpty && !again.isEmpty && code != again
            let reserved = !code.isEmpty && code == AppEncryptionParameters.defaultKey()
            call.send(args[0].text, [.bool(code.isEmpty), .bool(again.isEmpty), .bool(mismatch), .bool(reserved), .bool(args[1].isTruthy)])
        }
        libraries.implementSource("passcode.walletProtectionEnabled") { _, _, update in
            guard case .disable = mode else { return {} }
            let disposable = (PasscodeCredentialHooks.shared.walletProtection() |> take(1) |> deliverOnMainQueue).start(next: { protection in
                update(.bool(protection?.enabled ?? false))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("passcode.verifyCurrent") { args, call in
            let event = args[0].text
            let current = secret(call, "passcode.current")
            let started = verification.run({
                guard !current.isEmpty, current != AppEncryptionParameters.defaultKey() else { return false }
                let encryption = AppEncryptionParameters(path: rootPath)
                encryption.applyPasscode(current)
                return encryption.decrypt() != nil
            }, completion: { valid in
                call.send(event, [.bool(valid)])
            })
            if !started { call.send(event, [.bool(false)]) }
        }
        libraries.implementAction("passcode.apply") { args, call in
            let event = args[0].text
            let current = secret(call, "passcode.current")
            let replacement = secret(call, "passcode.new")
            let walletResetConfirmed = args[1].isTruthy
            let hooks = PasscodeCredentialHooks.shared

            let operation: (@escaping PasscodeCredentialSyncCompletion) -> Void
            switch mode {
            case .install:
                operation = { hooks.passcodeInstalled(replacement, $0) }
            case .change:
                operation = { hooks.passcodeChanged(current, replacement, $0) }
            case .disable:
                operation = { hooks.passcodeDisabled(current, $0) }
            case let .walletProtection(enabled):
                operation = { hooks.setWalletProtection(enabled, current, $0) }
            case let .walletBiometrics(enabled):
                operation = { hooks.setWalletBiometrics(enabled, current, $0) }
            }

            let complete: PasscodeCredentialSyncCompletion = { result in
                Queue.mainQueue().async {
                    switch result {
                    case let .failure(error):
                        let (status, seconds) = outcome(error)
                        call.send(event, [.string(status), .int(seconds)])
                    case .success:
                        switch mode {
                        case .install where installsForWallet:
                            hooks.setWalletProtection(true, replacement) { protection in
                                Queue.mainQueue().async {
                                    let status = (try? protection.get()) == nil ? "installedWithoutWalletProtection" : "saved"
                                    commit(sharedContext: sharedContext, mode: mode, replacement: replacement) {
                                        call.send(event, [.string(status), .int(0)])
                                    }
                                }
                            }
                        case .install, .change, .disable:
                            commit(sharedContext: sharedContext, mode: mode, replacement: replacement) {
                                call.send(event, [.string("saved"), .int(0)])
                            }
                        case .walletProtection, .walletBiometrics:
                            call.send(event, [.string("saved"), .int(0)])
                        }
                    }
                }
            }
            if walletResetConfirmed {
                hooks.retryAfterWalletProtectionReset(current: mode == .install ? nil : current, operation: operation, completion: complete)
            } else {
                operation(complete)
            }
        }
        return libraries
    }

    private static func outcome(_ error: PasscodeCredentialSyncError) -> (String, Int) {
        switch error {
        case .invalidCode:
            return ("invalidCode", 0)
        case let .cooldown(seconds):
            return ("cooldown", seconds)
        case .failed:
            return ("failed", 0)
        case .recoveryRequired:
            return ("recoveryRequired", 0)
        case .walletPasscodeWithoutDatabasePasscode:
            return ("earlierWalletPasscode", 0)
        case .walletPasscodeMismatch:
            return ("differentWalletPasscode", 0)
        }
    }

    private static func commit(sharedContext: any SharedAccountContextProtocol, mode: PasscodeMode, replacement: String, completion: @escaping () -> Void) {
        let disabling = mode == .disable
        sharedContext.appEncryptionValue.applyPasscode(disabling ? AppEncryptionParameters.defaultKey() : replacement)
        let challenge: PostboxAccessChallengeData = disabling ? .none : .plaintextPassword(value: "")
        _ = (sharedContext.accountManager.transaction { transaction in
            transaction.setAccessChallengeData(challenge)
        } |> deliverOnMainQueue).start(completed: {
            switch mode {
            case .install:
                Analytics.shared.send(AnalyticsEvents.settingsChange(.privacyPasscode(.enabled)))
            case .disable:
                Analytics.shared.send(AnalyticsEvents.settingsChange(.privacyPasscode(.disabled)))
            default:
                break
            }
            completion()
        })
    }
}
