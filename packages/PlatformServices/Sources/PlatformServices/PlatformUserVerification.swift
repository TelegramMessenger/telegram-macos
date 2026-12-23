import Foundation

public enum PlatformBiometryKind: Hashable {
    case fingerprint, face
}

public struct PlatformBiometry: Equatable {
    public let kind: PlatformBiometryKind?
    public let isAvailable: Bool

    public init(kind: PlatformBiometryKind?, isAvailable: Bool) {
        self.kind = kind
        self.isAvailable = isAvailable
    }

    public static let none = PlatformBiometry(kind: nil, isAvailable: false)
}

public enum PlatformUserVerificationMethod: Hashable {
    case biometrics, deviceOwner
}

public enum PlatformUserVerificationError: Error, Hashable {
    case unavailable, cancelled, failed
}

public protocol PlatformUserVerification: AnyObject {
    var biometry: PlatformBiometry { get }
    func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation
}

public final class HeadlessUserVerification: PlatformUserVerification {
    public var biometry: PlatformBiometry
    public var results: [PlatformUserVerificationMethod: Result<Void, PlatformUserVerificationError>] = [:]

    public init(biometry: PlatformBiometry = .none) {
        self.biometry = biometry
    }

    public func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        let result = results[method] ?? .failure(.unavailable)
        let work = DispatchWorkItem { completion(result) }
        DispatchQueue.main.async(execute: work)
        return PlatformBlockObservation { work.cancel() }
    }
}
