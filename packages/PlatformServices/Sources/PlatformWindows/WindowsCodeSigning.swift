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
        PlatformDERECDSASignature([UInt8](signature)).map { ($0.r, $0.s) }
    }

    static func ecdsaP1363(fromDER signature: Data, componentLength: Int) -> Data? {
        PlatformDERECDSASignature([UInt8](signature))?.p1363(componentLength: componentLength)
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
