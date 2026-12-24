import Foundation

public struct PlatformPasskeyClientData: Equatable, Sendable {
    public enum Ceremony: String, Sendable {
        case signIn = "webauthn.get"
        case registration = "webauthn.create"
    }

    private static let telegram = "telegram.org"

    public let relyingParty: String
    public let json: Data

    public init?(_ ceremony: Ceremony, relyingParty: String, challenge: Data) {
        guard relyingParty == Self.telegram, !challenge.isEmpty else { return nil }
        self.relyingParty = relyingParty
        let encoded = challenge.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        json = Data("{\"type\":\"\(ceremony.rawValue)\",\"challenge\":\"\(encoded)\",\"origin\":\"https://\(relyingParty)\",\"crossOrigin\":false}".utf8)
    }
}
