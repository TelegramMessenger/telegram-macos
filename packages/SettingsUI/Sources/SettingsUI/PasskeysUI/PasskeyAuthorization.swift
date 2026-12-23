import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit

enum RegistrationAuthorization {
    typealias Outcome = LoomPasskeyAuthorization

    static func authorize(_ options: String, in window: PlatformWindow) -> Signal<Outcome, NoError> {
        guard options.utf8.count <= LoomAssetServiceInterface.Operation.json.maxInputBytes else { return .single(.failed) }
        return Signal<String, NoError>.single(options)
        |> runOn(.concurrentDefaultQueue())
        |> map { options -> RegistrationOptions? in
            guard let value = try? LoomAssetClient.shared.value(Data(options.utf8), operation: .json) else { return nil }
            return try? LoomAssetMetadataDecoder.decode(RegistrationOptions.self, from: value)
        }
        |> deliverOnMainQueue
        |> mapToSignal { [weak window] params -> Signal<Outcome, NoError> in
            guard let window, let key = params?.publicKey,
                  let challenge = decodeBase64URL(key.challenge),
                  let userID = decodeBase64URL(key.user.id) else { return .single(.failed) }
            return Signal { subscriber in
                let registration = Platform.current.passkeys.register(relyingParty: key.rp.id, challenge: challenge, name: key.user.name, userID: userID, anchor: window) { result in
                    switch result {
                    case let .authorized(id, clientData, attestation):
                        subscriber.putNext(.authorized(id: id, clientData: clientData, attestation: attestation))
                    case .cancelled: subscriber.putNext(.cancelled)
                    case .failed: subscriber.putNext(.failed)
                    }
                    subscriber.putCompletion()
                }
                return ActionDisposable { registration.cancel() }
            }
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
