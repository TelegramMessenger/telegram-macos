import ContentDigest
import Foundation
import IsolatedXPC
import LoomAssetHelper
import LoomAssetWire
import PlatformMac
import PlatformServices
import Security

enum LoomPluginDeveloperVerifier {
    static let serviceBundleID = "ru.keepcoder.Telegram.LoomCMSVerifier"

    private struct Identity {
        let bundleID: String
        let certificate: Data
        let key: SecKey
        let name: String
        let requirement: String
    }

    private static let contentTypeData: [UInt8] = [
        0x30, 0x18, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03,
        0x31, 0x0b, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01
    ]
    private static let messageDigestPrefix: [UInt8] = [
        0x30, 0x2f, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04, 0x31, 0x22, 0x04, 0x20
    ]

    static func accepts(_ record: LoomCMSSignerRecord, digest: Data, key: SecKey) -> Bool {
        guard digest.count == 32 else { return false }
        let message: Data
        if let attributes = record.signedAttributes {
            let messageDigest = Data(messageDigestPrefix + SHA256Digest.hash(digest))
            guard attributes.range(of: messageDigest) != nil, attributes.range(of: Data(contentTypeData)) != nil else { return false }
            message = attributes
        } else {
            message = digest
        }
        let algorithm: SecKeyAlgorithm
        switch record.algorithm {
        case .rsaSHA256: algorithm = .rsaSignatureMessagePKCS1v15SHA256
        case .ecdsaSHA256: algorithm = .ecdsaSignatureMessageX962SHA256
        }
        guard SecKeyIsAlgorithmSupported(key, .verify, algorithm) else { return false }
        return SecKeyVerifySignature(key, algorithm, message as CFData, record.signature as CFData, nil)
    }

    private static let identity = authenticatedIdentity()

    @available(macOS 10.15, *)
    private static let verifier: IsolatedService? = identity.map { identity in
        IsolatedTransport(helper: .cmsVerifier, backend: XPCIsolatedBackend { _ in
            let connection = NSXPCConnection(serviceName: identity.bundleID)
            if #available(macOS 13.0, *) { connection.setCodeSigningRequirement(identity.requirement) }
            return connection
        })
    }

    private static func signingInfo(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }

    private static func authenticatedIdentity() -> Identity? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
            .appendingPathComponent(LoomCMSVerifierInterface.bundleName, isDirectory: true)
        guard let bundleID = Bundle(url: url)?.bundleIdentifier, bundleID == serviceBundleID else { return nil }
        var running: SecCode?
        var app: SecStaticCode?
        var helper: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(running, [], &app) == errSecSuccess, let app,
              let appInfo = signingInfo(app),
              let certificate = (appInfo[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
              let team = appInfo[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty,
              SecStaticCodeCreateWithPath(url as CFURL, [], &helper) == errSecSuccess, let helper,
              SecStaticCodeCheckValidity(helper, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
              let helperInfo = signingInfo(helper),
              helperInfo[kSecCodeInfoIdentifier as String] as? String == bundleID,
              helperInfo[kSecCodeInfoTeamIdentifier as String] as? String == team,
              let helperCertificate = (helperInfo[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return nil }
        let bytes = SecCertificateCopyData(certificate) as Data
        guard #available(macOS 10.14, *), SecCertificateCopyData(helperCertificate) as Data == bytes,
              let key = SecCertificateCopyKey(certificate) else { return nil }
        let fingerprint = LoomPluginPackage.hash(["certificate": bytes])
        let name = SecCertificateCopySubjectSummary(certificate) as String?
        let display = [name, team, String(fingerprint.prefix(16))].compactMap { $0 }.joined(separator: " · ")
        let requirement = "identifier \"\(bundleID)\" and certificate leaf = H\"\(MacCodeSignature.certificateDigest(bytes))\""
        var pin: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &pin) == errSecSuccess, let pin,
              SecStaticCodeCheckValidity(helper, SecCSFlags(rawValue: kSecCSStrictValidate), pin) == errSecSuccess else { return nil }
        return Identity(bundleID: bundleID, certificate: bytes, key: key, name: "developer:" + display, requirement: requirement)
    }

    static func verify(_ signature: LoomPluginSignature, _ digest: Data) throws -> String {
        let verifiedKey = Data(SHA256Digest.hash(signature.signature + digest))
        if let identity, verified.contains(verifiedKey) { return identity.name }
        guard !Thread.isMainThread, let identity, let verifier,
              let request = LoomCMSRequest(signature: signature.signature, digest: digest, certificate: identity.certificate),
              let record = verifier.signerRecord(request), accepts(record, digest: digest, key: identity.key) else {
            throw LoomPluginInstallFailure.localSignature
        }
        verified.insert(verifiedKey)
        return identity.name
    }

    private static let verified = VerifiedSignatures()

    private final class VerifiedSignatures {
        private let lock = NSLock()
        private var keys: [Data] = []

        func contains(_ key: Data) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return keys.contains(key)
        }

        func insert(_ key: Data) {
            lock.lock()
            defer { lock.unlock() }
            guard !keys.contains(key) else { return }
            keys.append(key)
            if keys.count > 32 { keys.removeFirst(keys.count - 32) }
        }
    }
}
