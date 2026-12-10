import CryptoKit
import Foundation
import LoomAssetWire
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

    @available(macOS 10.15, *)
    static func accepts(_ record: LoomCMSSignerRecord, digest: Data, key: SecKey) -> Bool {
        guard digest.count == 32 else { return false }
        let message: Data
        if let attributes = record.signedAttributes {
            let messageDigest = Data(messageDigestPrefix) + Data(SHA256.hash(data: digest))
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

    @available(macOS 10.15, *)
    private static let identity = authenticatedIdentity()

    private static func signingInfo(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }

    @available(macOS 10.15, *)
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
        guard SecCertificateCopyData(helperCertificate) as Data == bytes, let key = SecCertificateCopyKey(certificate) else { return nil }
        let fingerprint = LoomPluginPackage.hash(["certificate": bytes])
        let name = SecCertificateCopySubjectSummary(certificate) as String?
        let display = [name, team, String(fingerprint.prefix(16))].compactMap { $0 }.joined(separator: " · ")
        let certificateHash = Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let requirement = "identifier \"\(bundleID)\" and certificate leaf = H\"\(certificateHash)\""
        var pin: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &pin) == errSecSuccess, let pin,
              SecStaticCodeCheckValidity(helper, SecCSFlags(rawValue: kSecCSStrictValidate), pin) == errSecSuccess else { return nil }
        return Identity(bundleID: bundleID, certificate: bytes, key: key, name: "developer:" + display, requirement: requirement)
    }

    @available(macOS 10.15, *)
    static func verify(_ signature: LoomPluginSignature, _ digest: Data) throws -> String {
        let verifiedKey = Data(SHA256.hash(data: signature.signature + digest))
        if let identity, verified.contains(verifiedKey) { return identity.name }
        guard !Thread.isMainThread, let identity,
              LoomCMSVerifierInterface.acceptable(signature.signature, digest: digest, certificate: identity.certificate) else {
            throw LoomPluginInstallFailure.localSignature
        }
        let connection = NSXPCConnection(serviceName: identity.bundleID)
        if #available(macOS 13.0, *) { connection.setCodeSigningRequirement(identity.requirement) }
        connection.remoteObjectInterface = LoomCMSVerifierInterface.make()
        let result = Verification()
        let fail = { result.set(nil) }
        connection.invalidationHandler = fail
        connection.interruptionHandler = fail
        connection.resume()
        defer { connection.invalidate() }
        guard let verifier = connection.remoteObjectProxyWithErrorHandler({ _ in fail() }) as? LoomCMSVerifierProtocol else {
            throw LoomPluginInstallFailure.localSignature
        }
        verifier.verify(signature.signature, digest: digest, certificate: identity.certificate, reply: result.set)
        guard let reply = result.wait(), let record = LoomCMSSignerRecord.decode(reply),
              accepts(record, digest: digest, key: identity.key) else { throw LoomPluginInstallFailure.localSignature }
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

    private final class Verification {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var resolved = false
        private var record: Data?

        func set(_ value: Data?) {
            lock.lock()
            guard !resolved else { lock.unlock(); return }
            resolved = true
            record = value
            lock.unlock()
            done.signal()
        }

        func wait() -> Data? {
            guard done.wait(timeout: .now() + LoomCMSVerifierInterface.clientTimeout) == .success else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return record
        }
    }
}
