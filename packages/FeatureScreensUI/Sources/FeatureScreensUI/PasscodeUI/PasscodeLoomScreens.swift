import AppAnalytics
import BuildConfig
import Foundation
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils; import TelegramTheme
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore

extension PasscodeMode {
    var loom: (id: String, title: String, analytics: AnalyticsScreen) {
        switch self {
        case .install: ("install", "PasscodeController.Install.Title", .settingsPrivacyPasscodeSetup)
        case .change: ("change", "PasscodeController.Change.Title", .settingsPrivacyPasscodeSetup)
        case .disable: ("disable", "PasscodeController.Disable.Title", .settingsPrivacyPasscodeSetup)
        case .walletProtection: ("walletProtection", "PasscodeController.WalletProtection.Title", .walletProtection)
        case .walletBiometrics: ("walletBiometrics", "PasscodeController.WalletBiometrics.Title", .walletProtection)
        }
    }
}

public enum PasscodeLoomScreens {
    public typealias FormHooks = (checkNew: (String, Bool, LoomCall) -> Void, verifyCurrent: (String, LoomCall) -> Void, apply: (String, Bool, LoomCall) -> Void)
    public static func measure(_ call: LoomCall) -> Int {
        PasscodeStrengthEstimator.level((call.origin as? LoomView)?.secretField("passcode.new").text ?? "")
    }
    public static func form(_ call: LoomCall) -> FormHooks? {
        guard let host: PasscodeFormHost = call.ownerScreen?.hostObject("passcode") else { return nil }
        return (host.checkNew, host.verifyCurrent, host.apply)
    }

    public static func register() {
        LoomScreenRegistry.registerScreen("passcode.coldstart", bundle: .module) { _, arguments in
            arguments.native("lock", as: (any PasscodeLockSession).self)?.configuration()
        }
        LoomScreenRegistry.registerScreen("settings.passcode", bundle: .module) { environment, arguments in
            if let context = arguments.context,
               let mode = PasscodeMode(id: arguments.state["mode"]?.asString, enabled: arguments.state["enabled"]?.isTruthy == true) {
                let installsForWallet = arguments.state["installsForWallet"]?.isTruthy == true
                let presentation = mode.loom
                let host = PasscodeFormHost(sharedContext: context.sharedContext, mode: mode, installsForWallet: installsForWallet)
                var configuration = LoomScreenConfiguration(
                    title: environment.context.localize(presentation.title), state: ["mode": .string(presentation.id), "interactive": .bool(true)],
                    meta: ["analytics": .string(presentation.analytics.rawValue)]
                )
                configuration.configure = { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    _ = screen.hostObject("passcode") { host }
                    screen.popFromStack = { [weak screen] in
                        guard let screen, let navigation = screen.navigationController, navigation.controller === screen else { return }
                        navigation.back(animationStyle: .push)
                    }
                }
                return configuration
            }
            return LoomScreenConfiguration()
        }
        LoomScreenRegistry.registerScreen("settings.passcode_settings", bundle: .module, requiresAccount: true) { _, _ in LoomScreenConfiguration() }
    }
    public static func ensureRegistered() {
        if LoomScreenRegistry.entry("passcode.coldstart") == nil
            || LoomScreenRegistry.entry("settings.passcode") == nil
            || LoomScreenRegistry.entry("settings.passcode_settings") == nil { register() }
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
