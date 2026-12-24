import Foundation

public struct PlatformPasskeyClientData: Equatable, Sendable {
    public enum Ceremony: String, Sendable {
        case signIn = "webauthn.get"
        case registration = "webauthn.create"
    }

    public let relyingParty: String
    public let json: Data

    public init?(_ ceremony: Ceremony, relyingParty: String, challenge: Data) {
        guard Self.isHostName(relyingParty), !challenge.isEmpty else { return nil }
        self.relyingParty = relyingParty
        let encoded = challenge.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        json = Data("{\"type\":\"\(ceremony.rawValue)\",\"challenge\":\"\(encoded)\",\"origin\":\"https://\(relyingParty)\",\"crossOrigin\":false}".utf8)
    }

    private static func isHostName(_ name: String) -> Bool {
        guard (1 ... 253).contains(name.utf8.count) else { return false }
        return name.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false).allSatisfy { label in
            guard (1 ... 63).contains(label.count), let first = label.first, let last = label.last else { return false }
            let hyphen = UInt8(ascii: "-")
            return first != hyphen && last != hyphen && label.allSatisfy { (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == hyphen }
        }
    }
}
