import CommonCrypto
import Foundation
import IsolatedXPC
import PlatformServices
import Security

enum MacCodeSignature {
    static func certificateDigest(of bundle: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any], values[kSecCodeInfoIdentifier as String] != nil,
              let value = values[kSecCodeInfoTrust as String] else { return nil }
        let trust = value as! SecTrust
        var certificates = Data()
        for index in 0 ..< SecTrustGetCertificateCount(trust) {
            guard let certificate = SecTrustGetCertificateAtIndex(trust, index) else { return nil }
            certificates.append(SecCertificateCopyData(certificate) as Data)
        }
        return certificateDigest(certificates)
    }

    static func certificateDigest(_ certificates: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = CC_SHA1([UInt8](certificates), CC_LONG(certificates.count), &digest)
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }
}

final class MacCodeSigning: PlatformCodeSigning {
    var runningIdentity: PlatformCodeIdentity? {
        var running: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else { return nil }
        return identity(of: code)
    }

    func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? { validCode(at: url, requirement: nil).flatMap(identity(of:)) }

    func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? {
        let text = "identifier \"\(identity.identifier)\" and certificate leaf = H\"\(MacCodeSignature.certificateDigest(identity.certificate))\""
        guard !identity.identifier.contains(where: { "\"\\".contains($0) }), let requirement = compile(text),
              validCode(at: url, requirement: requirement) != nil else { return nil }
        return IsolatedTransport(helper: helper, backend: XPCIsolatedBackend { _ in
            let connection = NSXPCConnection(serviceName: identity.identifier)
            if #available(macOS 13.0, *) { connection.setCodeSigningRequirement(text) }
            return connection
        })
    }

    func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool {
        guard #available(macOS 10.14, *), let leaf = SecCertificateCreateWithData(nil, certificate as CFData),
              let key = SecCertificateCopyKey(leaf) else { return false }
        let native: SecKeyAlgorithm
        switch algorithm {
        case .rsaSHA256: native = .rsaSignatureMessagePKCS1v15SHA256
        case .ecdsaSHA256: native = .ecdsaSignatureMessageX962SHA256
        }
        return SecKeyIsAlgorithmSupported(key, .verify, native) && SecKeyVerifySignature(key, native, message as CFData, signature as CFData, nil)
    }

    func check(bundleAt url: URL, requirement text: String) -> PlatformCodeCheck {
        guard let code = staticCode(at: url) else { return .unsigned }
        guard let requirement = compile(text) else { return .invalidRequirement }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), requirement)
        return status == errSecSuccess ? .valid : .refused(status)
    }

    func requirement(_ text: String) -> PlatformCodeRequirement? { compile(text).map(MacCodeRequirement.init) }

    func peer(ofSocket descriptor: Int32) -> PlatformSocketPeer? {
        let size = MemoryLayout<audit_token_t>.size
        var token = [UInt32](repeating: 0, count: size / MemoryLayout<UInt32>.size)
        var length = socklen_t(size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return nil }
        return PlatformSocketPeer(processIdentifier: Int32(bitPattern: token[5]), processVersion: token[7], token: Data(bytes: token, count: size))
    }

    private func compile(_ text: String) -> SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    private func staticCode(at url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    private func validCode(at url: URL, requirement: SecRequirement?) -> SecStaticCode? {
        guard let code = staticCode(at: url),
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else { return nil }
        return code
    }

    private func identity(of code: SecStaticCode) -> PlatformCodeIdentity? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any],
              let identifier = values[kSecCodeInfoIdentifier as String] as? String,
              let team = values[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty,
              let certificate = (values[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return nil }
        return PlatformCodeIdentity(identifier: identifier, team: team, certificate: SecCertificateCopyData(certificate) as Data,
                                    certificateName: SecCertificateCopySubjectSummary(certificate) as String?)
    }
}

private final class MacCodeRequirement: PlatformCodeRequirement {
    private let requirement: SecRequirement

    init(_ requirement: SecRequirement) { self.requirement = requirement }

    func isMet(by peer: PlatformSocketPeer) -> Bool {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: peer.token] as CFDictionary, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
