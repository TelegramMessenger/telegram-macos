import Foundation
import LocalAuthentication
import Localization
import PasscodeCore
import SwiftSignalKit
import TelegramContext
import TGUIKit
import WalletContext

@available(macOS 10.15, *)
private func makeWalletPasscodePrompt(rootPath: String, namespace: String, lifetime: PasscodeSession.Lifetime, biometrics: Bool, session: Atomic<PasscodeSession?>, syncPasscodeCredential: @escaping (String, String) -> Void) -> WalletUIAuthorizationPrompt {
    let verify: (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void = { code, completion in
        Queue.concurrentDefaultQueue().async {
            let result: WalletUIPasscodeVerification
            do {
                syncPasscodeCredential(code, rootPath)
                let value = try PasscodeCredentialStore.shared.verify(code, scope: .resource(namespace: namespace), lifetime: lifetime)
                session.swap(value)?.invalidate()
                result = .authorized
            } catch PasscodeError.invalidCode {
                result = .invalidCode
            } catch let PasscodeError.cooldown(seconds) {
                result = .cooldown(seconds)
            } catch {
                result = .unavailable
            }
            Queue.mainQueue().async {
                completion(result)
            }
        }
    }
    let authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?
    if biometrics {
        authenticateBiometrics = { completion in
            let laContext = LAContext()
            laContext.localizedReason = L.wallet.biometricsConfirmAccess
            laContext.localizedFallbackTitle = ""
            laContext.touchIDAuthenticationAllowableReuseDuration = 0
            laContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: L.wallet.biometricsConfirmAccess) { success, _ in
                Queue.concurrentDefaultQueue().async {
                    let result: WalletUIPasscodeVerification
                    if success {
                        do {
                            let value = try authenticateWalletBiometrics(namespace: namespace, lifetime: lifetime, context: laContext)
                            session.swap(value)?.invalidate()
                            result = .authorized
                        } catch {
                            result = .cancelled
                        }
                    } else {
                        result = .cancelled
                    }
                    laContext.invalidate()
                    Queue.mainQueue().async {
                        completion(result)
                    }
                }
            }
        }
    } else {
        authenticateBiometrics = nil
    }
    return WalletUIAuthorizationPrompt(verify: verify, authenticateBiometrics: authenticateBiometrics)
}

@available(macOS 10.15, *)
public func requestWalletPasscodeAuthorization(context: (any AccountContextProtocol)?, request: WalletAuthorizationRequest) async throws -> PasscodeSession {
    guard let context, let hooks = WalletUIHooks.shared else {
        throw PasscodeError.cancelled
    }
    if request.reason == "TON Connect", !WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable {
        throw PasscodeError.cancelled
    }
    let settings = try walletProtectionSettings()
    guard settings.passcode != nil else {
        throw PasscodeError.authenticationRequired
    }
    let rootPath = context.sharedContext.accountManager.basePath.nsstring.deletingLastPathComponent
    let window = context.window
    let session = Atomic<PasscodeSession?>(value: nil)
    let prompt = makeWalletPasscodePrompt(rootPath: rootPath, namespace: request.namespace, lifetime: request.lifetime, biometrics: settings.enabled && settings.biometricsEnabled, session: session, syncPasscodeCredential: hooks.syncPasscodeCredential)
    let presentation = Atomic<(cancelled: Bool, dismiss: (() -> Void)?)>(value: (false, nil))
    return try await withTaskCancellationHandler(operation: {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PasscodeSession, Error>) in
            Queue.mainQueue().async {
                if presentation.with({ $0.cancelled }) {
                    continuation.resume(throwing: PasscodeError.cancelled)
                    return
                }
                let dismiss = presentWalletAuthorization(prompt, window: window, completion: { authorized in
                    _ = presentation.modify { ($0.cancelled, nil) }
                    if authorized, let value = session.swap(nil) {
                        continuation.resume(returning: value)
                    } else {
                        session.swap(nil)?.invalidate()
                        continuation.resume(throwing: PasscodeError.cancelled)
                    }
                })
                _ = presentation.modify { ($0.cancelled, dismiss) }
            }
        }
    }, onCancel: {
        let dismiss = presentation.modify { (true, $0.dismiss) }.dismiss
        Queue.mainQueue().async {
            dismiss?()
        }
    })
}
