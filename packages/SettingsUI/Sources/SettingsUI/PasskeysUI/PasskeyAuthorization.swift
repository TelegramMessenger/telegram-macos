import AuthenticationServices
import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomTelegramAPI
import SwiftSignalKit

@available(macOS 12.0, *)
final class RegistrationAuthorization: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    typealias Outcome = LoomPasskeyAuthorization

    private let window: ASPresentationAnchor
    private var controller: ASAuthorizationController?
    private var completion: ((Outcome) -> Void)?

    private init(window: ASPresentationAnchor, completion: @escaping (Outcome) -> Void) {
        self.window = window
        self.completion = completion
    }

    static func authorize(_ options: String, in window: ASPresentationAnchor) -> Signal<Outcome, NoError> {
        guard options.utf8.count <= LoomAssetServiceInterface.Operation.json.maxInputBytes else { return .single(.failed) }
        return Signal<String, NoError>.single(options)
        |> runOn(.concurrentDefaultQueue())
        |> map { options -> RegistrationOptions? in
            guard let value = try? LoomAssetClient.shared.value(Data(options.utf8), operation: .json) else { return nil }
            return try? LoomAssetMetadataDecoder.decode(RegistrationOptions.self, from: value)
        }
        |> deliverOnMainQueue
        |> mapToSignal { [weak window] params -> Signal<Outcome, NoError> in
            guard let window, let params, let request = request(params) else { return .single(.failed) }
            return authorize(request, in: window)
        }
    }

    private static func authorize(_ request: ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest, in window: ASPresentationAnchor) -> Signal<Outcome, NoError> {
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

    private static func request(_ params: RegistrationOptions) -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest? {
        guard let challenge = decodeBase64URL(params.publicKey.challenge),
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
