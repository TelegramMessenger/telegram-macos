import ModalAlerts
import AuthenticationServices
import Cocoa
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

@available(macOS 12.0, *)
public enum PasskeysLoomLibrary {
    public static func make(context: any AccountContextProtocol, passkeys: [TelegramPasskey]) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.passkeys])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        libraries.implementSource("passkeys.initial") { _, _, update in
            update(.list(passkeys.map(row)))
            return {}
        }
        libraries.implement("passkeys.limit") { _ in
            guard let value = context.appConfiguration.data?["passkeys_account_passkeys_max"] as? Double else { return .null }
            return .int(Int(Int32(value)))
        }
        libraries.implementSource("passkeys.create") { args, _, update in
            guard let attempt = args.first?.asInt, attempt > 0 else { return {} }
            func result(_ status: String, _ passkey: Value = .null) -> Value {
                .record(["attempt": .int(attempt), "status": .string(status), "passkey": passkey])
            }
            let signal = context.engine.auth.requestPasskeyRegistration()
                |> take(1)
                |> deliverOnMainQueue
                |> mapToSignal { options -> Signal<Value, NoError> in
                    guard let options, let request = RegistrationAuthorization.request(options) else {
                        return .single(result("failed"))
                    }
                    return RegistrationAuthorization.authorize(request, in: context.window)
                        |> deliverOnMainQueue
                        |> mapToSignal { authorization -> Signal<Value, NoError> in
                            switch authorization {
                            case let .authorized(id, clientData, attestation):
                                return context.engine.auth.requestCreatePasskey(id: id, clientData: clientData, attestationObject: attestation)
                                    |> take(1)
                                    |> deliverOnMainQueue
                                    |> map { passkey in
                                        passkey.map { result("created", row($0)) } ?? result("failed")
                                    }
                            case .cancelled:
                                return .single(result("cancelled"))
                            case .failed:
                                return .single(result("failed"))
                            }
                        }
                }

            var settled = false
            func publish(_ value: Value) {
                guard !settled else { return }
                settled = true
                update(value)
            }
            let disposable = signal.start(next: publish, completed: { publish(result("failed")) })
            return {
                settled = true
                disposable.dispose()
            }
        }
        libraries.implementSource("passkeys.delete") { args, call, update in
            guard let request = args.first, case let .record(fields) = request,
                  let id = fields["id"]?.asString, !id.isEmpty else { return {} }
            let window = ((call.origin as? NSView)?.window as? Window) ?? context.window
            var settled = false
            func publish(_ status: String) {
                guard !settled else { return }
                settled = true
                update(.record(["request": request, "status": .string(status)]))
            }
            let signal = context.engine.auth.deletePasskey(id: id)
                |> afterDisposed {
                    DispatchQueue.main.async { publish("cancelled") }
                }
            let disposable = showModalProgress(signal: signal, for: window).start(next: { deleted in
                publish(deleted ? "deleted" : "failed")
            }, completed: { publish("failed") })
            return {
                settled = true
                disposable.dispose()
            }
        }
        return libraries
    }

    private static func row(_ passkey: TelegramPasskey) -> Value {
        .record([
            "id": .string(passkey.id),
            "name": .string(passkey.name),
            "date": .string(stringForFullDate(timestamp: passkey.date)),
            "emojiId": passkey.emojiId.map { .int(Int($0)) } ?? .null,
        ])
    }
}

@available(macOS 12.0, *)
private final class RegistrationAuthorization: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    enum Outcome {
        case authorized(id: String, clientData: String, attestation: Data)
        case cancelled
        case failed
    }

    private let window: ASPresentationAnchor
    private var controller: ASAuthorizationController?
    private var completion: ((Outcome) -> Void)?

    private init(window: ASPresentationAnchor, completion: @escaping (Outcome) -> Void) {
        self.window = window
        self.completion = completion
    }

    static func authorize(_ request: ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest, in window: ASPresentationAnchor) -> Signal<Outcome, NoError> {
        Signal { subscriber in
            let authorization = RegistrationAuthorization(window: window, completion: { outcome in
                subscriber.putNext(outcome)
                subscriber.putCompletion()
            })
            let controller = ASAuthorizationController(authorizationRequests: [request])
            authorization.controller = controller
            controller.delegate = authorization
            controller.presentationContextProvider = authorization
            controller.performRequests()
            return ActionDisposable { authorization.cancel() }
        }
    }

    static func request(_ options: String) -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest? {
        guard let data = options.data(using: .utf8),
              let params = try? JSONDecoder().decode(RegistrationOptions.self, from: data),
              let challenge = decodeBase64URL(params.publicKey.challenge),
              let userID = decodeBase64URL(params.publicKey.user.id) else { return nil }
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: params.publicKey.rp.id)
        return provider.createCredentialRegistrationRequest(challenge: challenge, name: params.publicKey.user.name, userID: userID)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        window
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard controller === self.controller else { return }
        guard let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration,
              let clientData = String(data: credential.rawClientDataJSON, encoding: .utf8),
              let attestation = credential.rawAttestationObject else {
            finish(.failed)
            return
        }
        let id = credential.credentialID.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        finish(.authorized(id: id, clientData: clientData, attestation: attestation))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        guard controller === self.controller else { return }
        finish((error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .failed)
    }

    private func finish(_ outcome: Outcome) {
        controller = nil
        let callback = completion
        completion = nil
        callback?(outcome)
    }

    private func cancel() {
        let active = controller
        controller = nil
        completion = nil
        if #available(macOS 13.0, *) {
            active?.cancel()
        }
    }

    private static func decodeBase64URL(_ value: String) -> Data? {
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }

    private struct RegistrationOptions: Decodable {
        struct PublicKey: Decodable {
            struct RelyingParty: Decodable {
                let id: String
            }

            struct User: Decodable {
                let id: String
                let name: String
            }

            let rp: RelyingParty
            let challenge: String
            let user: User
        }

        let publicKey: PublicKey
    }
}
