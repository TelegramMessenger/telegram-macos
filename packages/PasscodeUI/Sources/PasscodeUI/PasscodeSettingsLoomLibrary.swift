import Cocoa
import InAppSettings
import InputDataUI
import LocalAuthentication
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import SystemPermissions
import TelegramContext
import TelegramCore
import TGUIKit

enum PasscodeSettingsLoomLibrary {
    static func record(hasPasscode: Bool, timeout: Int32?, biometric: Bool, useTouchId: Bool, walletAvailable: Bool, walletProtection: PasscodeWalletProtection?, walletBiometricsAvailable: Bool) -> Value {
        let protectionEnabled = walletProtection?.enabled == true
        let biometricsEnabled = walletProtection?.biometricsEnabled == true
        return .record([
            "ready": .bool(true),
            "hasPasscode": .bool(hasPasscode),
            "timeout": .int(timeout.map { Int($0) } ?? -1),
            "biometric": .bool(biometric),
            "useTouchId": .bool(useTouchId),
            "walletAvailable": .bool(walletAvailable),
            "walletEditable": .bool(walletProtection != nil),
            "walletProtection": .bool(protectionEnabled),
            "walletBiometrics": .bool(biometricsEnabled),
            "showWalletBiometrics": .bool(protectionEnabled && (walletBiometricsAvailable || biometricsEnabled)),
        ])
    }

    static func make(context: any AccountContextProtocol, installsForWallet: Bool) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.passcodeSettings])
        let accountManager = context.sharedContext.accountManager
        let walletAvailable = context.appConfiguration.getBoolValue("wallet_available", orElse: false)

        libraries.implementSource("passcodeSettings.state") { _, _, update in
            let signal = combineLatest(accountManager.accessChallengeData(), passcodeSettingsView(accountManager), additionalSettings(accountManager: accountManager), PasscodeCredentialHooks.shared.walletProtection())
            let disposable = (signal |> deliverOnMainQueue).start(next: { passcode, settings, additional, walletProtection in
                let hasPasscode: Bool
                switch passcode.data {
                case .none: hasPasscode = false
                default: hasPasscode = true
                }
                let laContext = LAContext()
                update(record(hasPasscode: hasPasscode, timeout: settings.timeout, biometric: laContext.canUseBiometric, useTouchId: additional.useTouchId, walletAvailable: walletAvailable, walletProtection: walletProtection, walletBiometricsAvailable: laContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("passcodeSettings.open") { args, call in
            let mode: PasscodeMode
            switch args.first?.text {
            case "install": mode = .install
            case "change": mode = .change
            case "disable": mode = .disable
            case "walletProtection": mode = .walletProtection(enabled: args.count > 1 && args[1].isTruthy)
            case "walletBiometrics": mode = .walletBiometrics(enabled: args.count > 1 && args[1].isTruthy)
            default: return
            }
            PasscodeLoomScreens.ensureRegistered()
            guard let controller = LoomScreens.controller(
                "settings.passcode",
                context: context,
                native: ["mode": mode, "installsForWallet": installsForWallet]
            ) as? LoomScreenController else { return }
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
            controller.popFromStack = { [weak controller, weak navigation] in
                guard let controller, let navigation, navigation.controller === controller else { return }
                navigation.back(animationStyle: .push)
            }
            navigation.push(controller)
        }
        libraries.implementAction("passcodeSettings.setTimeout") { args, _ in
            let seconds = args.first?.asInt ?? -1
            _ = updatePasscodeSettings(accountManager, {
                $0.withUpdatedTimeout(seconds < 0 ? nil : Int32(seconds))
            }).start()
        }
        libraries.implementAction("passcodeSettings.setTouchId") { args, _ in
            let enabled = args.first?.isTruthy ?? false
            _ = updateAdditionalSettingsInteractively(accountManager: accountManager, { $0.withUpdatedTouchId(enabled) }).start()
        }
        return libraries
    }
}
