import LoomCore
import PasscodeCore
import SwiftSignalKit
import TelegramContext
import WalletContext

@available(macOS 10.15, *)
private func makeWalletPasscodePrompt(
    rootPath: String,
    namespace: String,
    lifetime: PasscodeSession.Lifetime,
    biometrics: Bool,
    session: Atomic<PasscodeSession?>,
    syncPasscodeCredential: @escaping (String, String) -> Void,
    authenticateBiometricsPrompt: @escaping (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void
) -> LoomLibraries {
    let verify: (String, @escaping ([Value]) -> Void) -> Void = { code, completion in
        Queue.concurrentDefaultQueue().async {
            let result: [Value]
            do {
                syncPasscodeCredential(code, rootPath)
                let value = try PasscodeCredentialStore.shared.verify(code, scope: .resource(namespace: namespace), lifetime: lifetime)
                session.swap(value)?.invalidate()
                result = ["authorized", 0]
            } catch PasscodeError.invalidCode {
                result = ["invalidCode", 0]
            } catch let PasscodeError.cooldown(seconds) {
                result = ["cooldown", .int(seconds)]
            } catch {
                result = ["unavailable", 0]
            }
            Queue.mainQueue().async {
                completion(result)
            }
        }
    }
    let authenticateBiometrics: ((@escaping ([Value]) -> Void) -> Void)?
    if biometrics {
        authenticateBiometrics = { completion in
            authenticateBiometricsPrompt(namespace, lifetime, L.wallet.biometricsConfirmAccess) { value in
                let result: [Value]
                if let value {
                    session.swap(value)?.invalidate()
                    result = ["authorized", 0]
                } else {
                    result = ["cancelled", 0]
                }
                Queue.mainQueue().async {
                    completion(result)
                }
            }
        }
    } else {
        authenticateBiometrics = nil
    }
    return LoomLibraries.secretPrompt(field: "walletAuthorize.passcode", empty: ["empty", 0], biometrics: authenticateBiometrics, submit: verify)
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
    let biometrics = settings.enabled && settings.biometricsEnabled
    let presentation = Atomic<(cancelled: Bool, dismiss: (() -> Void)?)>(value: (false, nil))
    return try await withTaskCancellationHandler(operation: {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PasscodeSession, Error>) in
            Queue.mainQueue().async {
                if presentation.with({ $0.cancelled }) {
                    continuation.resume(throwing: PasscodeError.cancelled)
                    return
                }
                let prompt = makeWalletPasscodePrompt(
                    rootPath: rootPath,
                    namespace: request.namespace,
                    lifetime: request.lifetime,
                    biometrics: biometrics,
                    session: session,
                    syncPasscodeCredential: hooks.syncPasscodeCredential,
                    authenticateBiometricsPrompt: hooks.authenticateBiometrics
                )
                let dismiss = presentWalletAuthorization(prompt, biometrics: biometrics, window: window, completion: { authorized in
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
