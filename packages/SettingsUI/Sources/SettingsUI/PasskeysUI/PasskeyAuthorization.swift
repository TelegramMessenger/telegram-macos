import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit

enum PasskeyAuthorization {
    static func authorize(_ options: String, in window: PlatformWindow) -> Signal<LoomPasskeyAuthorization, NoError> {
        guard options.utf8.count <= LoomAssetServiceInterface.Operation.json.maxInputBytes else { return .single(.failed) }
        return Signal<String, NoError>.single(options)
        |> runOn(.concurrentDefaultQueue())
        |> map { options -> RegistrationOptions? in
            guard let value = try? LoomAssetClient.shared.value(Data(options.utf8), operation: .json) else { return nil }
            return try? LoomAssetMetadataDecoder.decode(RegistrationOptions.self, from: value)
        }
        |> deliverOnMainQueue
        |> mapToSignal { [weak window] params -> Signal<LoomPasskeyAuthorization, NoError> in
            guard let window, let request = params.flatMap(request) else { return .single(.failed) }
            return Signal { subscriber in
                let registration = Platform.current.passkeys.register(request, anchor: window) { result in
                    subscriber.putNext(outcome(result))
                    subscriber.putCompletion()
                }
                return ActionDisposable { registration.cancel() }
            }
        }
    }

    private static func request(_ params: RegistrationOptions) -> PlatformPasskeyRegistrationRequest? {
        guard let challenge = decodeBase64URL(params.publicKey.challenge), let userID = decodeBase64URL(params.publicKey.user.id) else { return nil }
        return PlatformPasskeyRegistrationRequest(relyingParty: params.publicKey.rp.id, challenge: challenge, userName: params.publicKey.user.name, userID: userID,
                                                  algorithms: params.publicKey.pubKeyCredParams?.compactMap(\.alg) ?? [])
    }

    static func outcome(_ result: Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> LoomPasskeyAuthorization {
        switch result {
        case let .success(registration):
            guard let clientData = String(data: registration.clientDataJSON, encoding: .utf8) else { return .failed }
            let id = registration.credentialID.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return .authorized(id: id, clientData: clientData, attestation: registration.attestation)
        case .failure(.cancelled): return .cancelled
        case .failure(.failed): return .failed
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

            struct CredentialParameters: Decodable {
                let alg: Int?
            }

            let rp: RelyingParty
            let challenge: String
            let user: User
            let pubKeyCredParams: [CredentialParameters]?
        }

        let publicKey: PublicKey
    }
}
