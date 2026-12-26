import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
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

    #if os(Linux) || os(Android)
    public func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
        var credentials: [pid_t] = [0, 0, 0]
        var length = socklen_t(MemoryLayout<pid_t>.size * credentials.count)
        guard getsockopt(descriptor, SOL_SOCKET, SO_PEERCRED, &credentials, &length) == 0, credentials[0] > 0,
              let process = LinuxProcessStatus(credentials[0]) else { return nil }
        return PlatformSocketPeer(processIdentifier: credentials[0], processVersion: UInt32(truncatingIfNeeded: process.startTime), token: Data())
    }
    #endif
}

package struct PlatformDERECDSASignature: Equatable {
    package let r: [UInt8]
    package let s: [UInt8]

    package init?(_ bytes: [UInt8], maximumComponentBytes: Int? = nil) {
        guard (8 ... 256).contains(bytes.count), bytes[0] == 0x30 else { return nil }
        var offset = 1
        guard let bodyLength = Self.readLength(bytes, offset: &offset), offset + bodyLength == bytes.count,
              let r = Self.readPositiveInteger(bytes, offset: &offset),
              let s = Self.readPositiveInteger(bytes, offset: &offset),
              offset == bytes.count,
              maximumComponentBytes.map({ r.count <= $0 && s.count <= $0 }) ?? true else {
            return nil
        }
        (self.r, self.s) = (r, s)
    }

    package func p1363(componentLength: Int) -> Data? {
        guard (1 ... 66).contains(componentLength), r.count <= componentLength, s.count <= componentLength else { return nil }
        var output = [UInt8](repeating: 0, count: componentLength * 2)
        output.replaceSubrange(componentLength - r.count ..< componentLength, with: r)
        output.replaceSubrange(componentLength * 2 - s.count ..< componentLength * 2, with: s)
        return Data(output)
    }

    private static func readLength(_ bytes: [UInt8], offset: inout Int) -> Int? {
        guard offset < bytes.count else { return nil }
        let first = bytes[offset]
        offset += 1
        if first < 0x80 { return Int(first) }
        let octets = Int(first & 0x7f)
        guard (1 ... 2).contains(octets), offset + octets <= bytes.count else { return nil }
        let value = bytes[offset ..< offset + octets].reduce(0) { ($0 << 8) | Int($1) }
        offset += octets
        return value >= (octets == 1 ? 0x80 : 0x100) ? value : nil
    }

    private static func readPositiveInteger(_ bytes: [UInt8], offset: inout Int) -> [UInt8]? {
        guard offset < bytes.count, bytes[offset] == 0x02 else { return nil }
        offset += 1
        guard let length = readLength(bytes, offset: &offset), length > 0, offset + length <= bytes.count else { return nil }
        var slice = bytes[offset ..< offset + length]
        offset += length
        guard let first = slice.first, first & 0x80 == 0 else { return nil }
        if first == 0 {
            slice = slice.dropFirst()
            guard let next = slice.first, next & 0x80 != 0 else { return nil }
        }
        return Array(slice)
    }
}
