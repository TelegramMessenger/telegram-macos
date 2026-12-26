import Foundation

public struct PlatformPlace: Equatable {
    public let street, city, country, countryCode, state: String?
    public init(street: String?, city: String?, country: String?, countryCode: String?, state: String?) {
        (self.street, self.city, self.country, self.countryCode, self.state) = (street, city, country, countryCode, state)
    }
}

public struct PlatformCoordinate: Equatable {
    public let latitude, longitude: Double
    public init?(latitude: Double, longitude: Double) {
        guard (-90.0 ... 90.0).contains(latitude), (-180.0 ... 180.0).contains(longitude) else { return nil }
        (self.latitude, self.longitude) = (latitude, longitude)
    }
    public func distance(to other: PlatformCoordinate) -> Double {
        let radians = Double.pi / 180, (lat1, lat2) = (latitude * radians, other.latitude * radians)
        let a = pow(sin((lat2 - lat1) / 2), 2) + cos(lat1) * cos(lat2) * pow(sin((other.longitude - longitude) * radians / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(a)))
    }
}

public protocol PlatformGeocoder: AnyObject {
    var isSupported: Bool { get }
    func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation
    func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation
}

public extension PlatformGeocoder {
    var isSupported: Bool { true }
}

final class UnavailableGeocoder: PlatformGeocoder {
    let isSupported = false
    func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
        completion(nil)
        return PlatformBlockObservation {}
    }
    func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
        completion(nil)
        return PlatformBlockObservation {}
    }
}

public struct PlatformPasskeyAssertion: Equatable {
    public let credentialID, clientDataJSON, authenticatorData, signature, userID: Data
    public init(credentialID: Data, clientDataJSON: Data, authenticatorData: Data, signature: Data, userID: Data) {
        (self.credentialID, self.clientDataJSON, self.authenticatorData, self.signature, self.userID) = (credentialID, clientDataJSON, authenticatorData, signature, userID)
    }
}

public struct PlatformPasskeyRegistrationRequest: Equatable {
    public let relyingParty, userName: String
    public let challenge, userID: Data
    public let algorithms: [Int]
    public init(relyingParty: String, challenge: Data, userName: String, userID: Data, algorithms: [Int] = []) {
        (self.relyingParty, self.challenge, self.userName, self.userID, self.algorithms) = (relyingParty, challenge, userName, userID, algorithms)
    }
}

public struct PlatformPasskeyRegistration: Equatable {
    public let credentialID, clientDataJSON, attestation: Data
    public init(credentialID: Data, clientDataJSON: Data, attestation: Data) {
        (self.credentialID, self.clientDataJSON, self.attestation) = (credentialID, clientDataJSON, attestation)
    }
}

public enum PlatformPasskeyError: Error { case cancelled, failed }

public protocol PlatformPasskeys: AnyObject {
    var isAvailable: Bool { get }
    func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void)
    func register(_ request: PlatformPasskeyRegistrationRequest, anchor: PlatformWindow, completion: @escaping (Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> Void) -> PlatformObservation
}

public extension PlatformPasskeys {
    var isAvailable: Bool { true }

    func register(_ request: PlatformPasskeyRegistrationRequest, anchor: PlatformWindow, completion: @escaping (Result<PlatformPasskeyRegistration, PlatformPasskeyError>) -> Void) -> PlatformObservation {
        completion(.failure(.failed))
        return PlatformBlockObservation {}
    }
}

final class UnavailablePasskeys: PlatformPasskeys {
    let isAvailable = false

    func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) {
        completion(nil)
    }
}
