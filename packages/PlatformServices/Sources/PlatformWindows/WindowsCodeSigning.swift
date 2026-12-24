import Foundation
import PlatformServices
#if os(Windows)
import PlatformWindowsCodeSigningNative
#endif

public protocol WindowsCodeSigningHost: AnyObject {
    func runningIdentity() -> PlatformCodeIdentity?
    func identity(atPath path: String) -> PlatformCodeIdentity?
    func verifyRSASHA256(signature: Data, message: Data, certificate: Data) -> Bool
    func verifyECDSASHA256(signature: Data, message: Data, certificate: Data) -> Bool
}

public final class WindowsCodeSigning: PlatformCodeSigning {
    public typealias ServiceFactory = (_ helper: IsolatedHelper, _ url: URL, _ identity: PlatformCodeIdentity) -> IsolatedService?

    private static let maximumSignatureBytes = 8192
    private static let maximumCertificateBytes = 65536
    private static let maximumPathUnits = 32767

    private let host: WindowsCodeSigningHost
    private let makeService: ServiceFactory?

    public init(host: WindowsCodeSigningHost, makeService: ServiceFactory? = nil) {
        self.host = host
        self.makeService = makeService
    }

    #if os(Windows)
    public convenience init(makeService: ServiceFactory? = nil) {
        self.init(host: NativeWindowsCodeSigningHost(), makeService: makeService)
    }
    #endif

    public var runningIdentity: PlatformCodeIdentity? {
        validatedIdentity(host.runningIdentity())
    }

    public func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? {
        guard let path = normalizedFilePath(url) else { return nil }
        return validatedIdentity(host.identity(atPath: path))
    }

    public func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? {
        guard isValidIdentity(identity),
              let path = normalizedFilePath(url),
              let actual = validatedIdentity(host.identity(atPath: path)),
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
              certificate.count <= Self.maximumCertificateBytes else {
            return false
        }
        switch algorithm {
        case .rsaSHA256:
            return host.verifyRSASHA256(signature: signature, message: message, certificate: certificate)
        case .ecdsaSHA256:
            guard let padded = Self.ecdsaP1363(fromDER: signature, componentLength: 66) else { return false }
            return host.verifyECDSASHA256(signature: padded, message: message, certificate: certificate)
        }
    }

    private func normalizedFilePath(_ url: URL) -> String? {
        guard url.isFileURL else { return nil }
        let path = url.displayPath
        guard !path.isEmpty, !path.utf8.contains(0), path.utf16.count <= Self.maximumPathUnits else { return nil }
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

    static func parseECDSADERSignature(_ signature: Data) -> (r: [UInt8], s: [UInt8])? {
        let bytes = [UInt8](signature)
        guard bytes.count >= 8, bytes.count <= 256, bytes[0] == 0x30 else { return nil }
        var offset = 1
        guard let sequenceLength = readDERLength(bytes, end: bytes.count, offset: &offset),
              offset + sequenceLength == bytes.count else {
            return nil
        }
        guard let r = readDERPositiveInteger(bytes, end: bytes.count, offset: &offset),
              let s = readDERPositiveInteger(bytes, end: bytes.count, offset: &offset),
              offset == bytes.count else {
            return nil
        }
        return (r, s)
    }

    static func ecdsaP1363(fromDER signature: Data, componentLength: Int) -> Data? {
        guard componentLength > 0, componentLength <= 66,
              let components = parseECDSADERSignature(signature),
              components.r.count <= componentLength,
              components.s.count <= componentLength else {
            return nil
        }
        var output = [UInt8](repeating: 0, count: componentLength * 2)
        let rOffset = componentLength - components.r.count
        for index in components.r.indices {
            output[rOffset + index] = components.r[index]
        }
        let sOffset = componentLength * 2 - components.s.count
        for index in components.s.indices {
            output[sOffset + index] = components.s[index]
        }
        return Data(output)
    }

    private static func readDERLength(_ bytes: [UInt8], end: Int, offset: inout Int) -> Int? {
        guard offset < end else { return nil }
        let first = bytes[offset]
        offset += 1
        if first < 0x80 {
            return Int(first)
        }
        if first == 0x80 {
            return nil
        }
        let octets = Int(first & 0x7f)
        guard octets <= 2, offset + octets <= end else { return nil }
        var value = 0
        for index in 0 ..< octets {
            value = (value << 8) | Int(bytes[offset + index])
        }
        offset += octets
        if octets == 1, value < 0x80 { return nil }
        if octets == 2, value < 0x100 { return nil }
        return value
    }

    private static func readDERPositiveInteger(_ bytes: [UInt8], end: Int, offset: inout Int) -> [UInt8]? {
        guard offset < end, bytes[offset] == 0x02 else { return nil }
        offset += 1
        guard let length = readDERLength(bytes, end: end, offset: &offset),
              length > 0,
              offset + length <= end else {
            return nil
        }
        var start = offset
        var count = length
        offset += length
        if bytes[start] & 0x80 != 0 {
            return nil
        }
        if count > 1, bytes[start] == 0x00 {
            guard bytes[start + 1] & 0x80 != 0 else { return nil }
            start += 1
            count -= 1
        }
        let slice = Array(bytes[start ..< (start + count)])
        guard slice.contains(where: { $0 != 0 }) else { return nil }
        return slice
    }
}

#if os(Windows)
private final class NativeWindowsCodeSigningHost: WindowsCodeSigningHost {
    func runningIdentity() -> PlatformCodeIdentity? {
        guard let raw = platform_windows_code_signing_read_running_identity() else { return nil }
        defer { platform_windows_code_signing_identity_free(raw) }
        return decodeIdentity(raw)
    }

    func identity(atPath path: String) -> PlatformCodeIdentity? {
        let units = Array(path.utf16)
        guard !units.isEmpty else { return nil }
        guard let raw = platform_windows_code_signing_read_identity(units, units.count) else { return nil }
        defer { platform_windows_code_signing_identity_free(raw) }
        return decodeIdentity(raw)
    }

    func verifyRSASHA256(signature: Data, message: Data, certificate: Data) -> Bool {
        let sigBytes = [UInt8](signature)
        let msgBytes = [UInt8](message)
        let certBytes = [UInt8](certificate)
        return platform_windows_code_signing_verify_rsa_sha256(
            sigBytes,
            sigBytes.count,
            msgBytes,
            msgBytes.count,
            certBytes,
            certBytes.count
        ) != 0
    }

    func verifyECDSASHA256(signature: Data, message: Data, certificate: Data) -> Bool {
        let sigBytes = [UInt8](signature)
        let msgBytes = [UInt8](message)
        let certBytes = [UInt8](certificate)
        return platform_windows_code_signing_verify_ecdsa_sha256(
            sigBytes,
            sigBytes.count,
            msgBytes,
            msgBytes.count,
            certBytes,
            certBytes.count
        ) != 0
    }

    private func decodeIdentity(_ raw: OpaquePointer) -> PlatformCodeIdentity? {
        let identifierLength = platform_windows_code_signing_identity_identifier(raw, nil, 0)
        let teamLength = platform_windows_code_signing_identity_team(raw, nil, 0)
        let certLength = platform_windows_code_signing_identity_certificate(raw, nil, 0)
        guard identifierLength > 0, teamLength > 0, certLength > 0 else { return nil }

        var identifierUnits = [UInt16](repeating: 0, count: identifierLength)
        _ = platform_windows_code_signing_identity_identifier(raw, &identifierUnits, identifierLength)
        var teamUnits = [UInt16](repeating: 0, count: teamLength)
        _ = platform_windows_code_signing_identity_team(raw, &teamUnits, teamLength)
        var certBytes = [UInt8](repeating: 0, count: certLength)
        _ = platform_windows_code_signing_identity_certificate(raw, &certBytes, certLength)

        let nameLength = platform_windows_code_signing_identity_certificate_name(raw, nil, 0)
        let certificateName: String?
        if nameLength > 0 {
            var nameUnits = [UInt16](repeating: 0, count: nameLength)
            _ = platform_windows_code_signing_identity_certificate_name(raw, &nameUnits, nameLength)
            certificateName = String(decoding: nameUnits, as: UTF16.self)
        } else {
            certificateName = nil
        }

        return PlatformCodeIdentity(
            identifier: String(decoding: identifierUnits, as: UTF16.self),
            team: String(decoding: teamUnits, as: UTF16.self),
            certificate: Data(certBytes),
            certificateName: certificateName
        )
    }
}
#endif
