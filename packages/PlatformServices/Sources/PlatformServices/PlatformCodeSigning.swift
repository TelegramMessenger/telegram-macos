import Foundation

public struct PlatformCodeIdentity: Equatable {
    public let identifier: String
    public let team: String
    public let certificate: Data
    public let certificateName: String?

    public init(identifier: String, team: String, certificate: Data, certificateName: String? = nil) {
        (self.identifier, self.team, self.certificate, self.certificateName) = (identifier, team, certificate, certificateName)
    }
}

public enum PlatformSignatureAlgorithm { case rsaSHA256, ecdsaSHA256 }

public protocol PlatformCodeSigning: AnyObject {
    var runningIdentity: PlatformCodeIdentity? { get }
    func identity(ofBundleAt url: URL) -> PlatformCodeIdentity?
    func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService?
    func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool
}

final class UnsignedCode: PlatformCodeSigning {
    var runningIdentity: PlatformCodeIdentity? { nil }
    func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? { nil }
    func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? { nil }
    func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool { false }
}
