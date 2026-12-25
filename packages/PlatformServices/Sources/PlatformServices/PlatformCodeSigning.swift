import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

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

public struct PlatformSocketPeer: Hashable {
    public let processIdentifier: Int32
    public let processVersion: UInt32
    public let token: Data

    public init(processIdentifier: Int32, processVersion: UInt32, token: Data) {
        (self.processIdentifier, self.processVersion, self.token) = (processIdentifier, processVersion, token)
    }
}

public enum PlatformCodeCheck: Equatable {
    case valid, unsigned, invalidRequirement
    case refused(Int32)
}

public protocol PlatformCodeRequirement: AnyObject {
    func isMet(by peer: PlatformSocketPeer) -> Bool
}

public protocol PlatformCodeSigning: AnyObject {
    var runningIdentity: PlatformCodeIdentity? { get }
    func identity(ofBundleAt url: URL) -> PlatformCodeIdentity?
    func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService?
    func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool
    func check(bundleAt url: URL, requirement: String) -> PlatformCodeCheck
    func requirement(_ text: String) -> PlatformCodeRequirement?
    func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer?
}

public extension PlatformCodeSigning {
    func check(bundleAt url: URL, requirement: String) -> PlatformCodeCheck { .unsigned }
    func requirement(_ text: String) -> PlatformCodeRequirement? { nil }
    func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? { nil }
}

public final class UnsignedCode: PlatformCodeSigning {
    public typealias Verifier = (_ signature: Data, _ message: Data, _ algorithm: PlatformSignatureAlgorithm, _ certificate: Data) -> Bool

    private let verifySignature: Verifier?

    public init(verifySignature: Verifier? = nil) { self.verifySignature = verifySignature }

    public var runningIdentity: PlatformCodeIdentity? { nil }
    public func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? { nil }
    public func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? { nil }
    public func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool {
        verifySignature?(signature, message, algorithm, certificate) ?? false
    }

    #if os(Linux)
    public func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
        var credentials: [pid_t] = [0, 0, 0]
        var length = socklen_t(MemoryLayout<pid_t>.size * credentials.count)
        guard getsockopt(descriptor, SOL_SOCKET, SO_PEERCRED, &credentials, &length) == 0, credentials[0] > 0,
              let process = LinuxProcessStatus(credentials[0]) else { return nil }
        return PlatformSocketPeer(processIdentifier: credentials[0], processVersion: UInt32(truncatingIfNeeded: process.startTime), token: Data())
    }
    #endif
}
