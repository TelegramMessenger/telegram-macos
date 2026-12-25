import Foundation
import PlatformServices

public protocol LinuxCodeSigningHost: AnyObject {
    func runningIdentity() -> PlatformCodeIdentity?
    func identity(atPath path: String) -> PlatformCodeIdentity?
    func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer?
}

public extension LinuxCodeSigningHost {
    func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
        LinuxCodeSigning.socketPeer(descriptor)
    }
}

public final class LinuxCodeSigning: PlatformCodeSigning {
    public typealias SignatureVerifier = (_ signature: Data, _ message: Data, _ algorithm: PlatformSignatureAlgorithm, _ certificate: Data) -> Bool
    public typealias ServiceFactory = (_ helper: IsolatedHelper, _ url: URL, _ identity: PlatformCodeIdentity) -> IsolatedService?

    private static let maximumSignatureBytes = 8192
    private static let maximumCertificateBytes = 65536
    private static let maximumPathBytes = 4096
    private static let peerFallback: PlatformCodeSigning = Platform.headless().codeSigning

    private let host: LinuxCodeSigningHost?
    private let verifySignature: SignatureVerifier?
    private let makeService: ServiceFactory?

    public init(host: LinuxCodeSigningHost? = nil, verifySignature: SignatureVerifier? = nil, makeService: ServiceFactory? = nil) {
        self.host = host
        self.verifySignature = verifySignature
        self.makeService = makeService
    }

    public var runningIdentity: PlatformCodeIdentity? {
        validatedIdentity(host?.runningIdentity())
    }

    public func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? {
        guard let path = normalizedFilePath(url) else { return nil }
        return validatedIdentity(host?.identity(atPath: path))
    }

    public func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? {
        guard isValidIdentity(identity),
              let path = normalizedFilePath(url),
              let actual = validatedIdentity(host?.identity(atPath: path)),
              actual.identifier == identity.identifier,
              actual.team == identity.team,
              actual.certificate == identity.certificate else {
            return nil
        }
        return makeService?(helper, url, actual)
    }

    public func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool {
        guard !signature.isEmpty,
              signature.count <= Self.maximumSignatureBytes,
              !certificate.isEmpty,
              certificate.count <= Self.maximumCertificateBytes,
              let verifySignature else {
            return false
        }
        return verifySignature(signature, message, algorithm, certificate)
    }

    public func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
        if let host { return host.peer(ofSocket: descriptor) }
        return Self.socketPeer(descriptor)
    }

    static func socketPeer(_ descriptor: Int32) -> PlatformSocketPeer? {
        peerFallback.peer(ofSocket: descriptor)
    }

    private func normalizedFilePath(_ url: URL) -> String? {
        guard url.isFileURL else { return nil }
        let path = url.displayPath
        guard !path.isEmpty, !path.utf8.contains(0), path.utf8.count <= Self.maximumPathBytes else { return nil }
        return path
    }

    private func validatedIdentity(_ identity: PlatformCodeIdentity?) -> PlatformCodeIdentity? {
        guard let identity, isValidIdentity(identity) else { return nil }
        return identity
    }

    private func isValidIdentity(_ identity: PlatformCodeIdentity) -> Bool {
        guard !identity.identifier.isEmpty,
              !identity.team.isEmpty,
              !identity.certificate.isEmpty,
              identity.certificate.count <= Self.maximumCertificateBytes,
              !identity.identifier.utf8.contains(0),
              !identity.team.utf8.contains(0) else {
            return false
        }
        if let name = identity.certificateName, name.utf8.contains(0) {
            return false
        }
        return true
    }
}
