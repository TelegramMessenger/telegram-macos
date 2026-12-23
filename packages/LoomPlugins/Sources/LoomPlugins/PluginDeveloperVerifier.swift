import ContentDigest
import Foundation
import LoomAssetHelper
import LoomAssetWire
import PlatformServices

final class LoomPluginDeveloperVerifier {
    static let serviceBundleID = "ru.keepcoder.Telegram.LoomCMSVerifier"

    private static let contentTypeData: [UInt8] = [
        0x30, 0x18, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03,
        0x31, 0x0b, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01
    ]
    private static let messageDigestPrefix: [UInt8] = [
        0x30, 0x2f, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04, 0x31, 0x22, 0x04, 0x20
    ]

    private static let installed: LoomPluginDeveloperVerifier? = {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
            .appendingPathComponent(LoomCMSVerifierInterface.bundleName, isDirectory: true)
        guard Bundle(url: url)?.bundleIdentifier == serviceBundleID else { return nil }
        return LoomPluginDeveloperVerifier(signing: Platform.current.codeSigning, helper: url)
    }()

    static func verify(_ signature: LoomPluginSignature, _ digest: Data) throws -> String {
        guard let installed else { throw LoomPluginInstallFailure.localSignature }
        return try installed.verify(signature, digest)
    }

    static func accepts(_ record: LoomCMSSignerRecord, digest: Data, certificate: Data, signing: PlatformCodeSigning = Platform.current.codeSigning) -> Bool {
        guard digest.count == 32 else { return false }
        let message: Data
        if let attributes = record.signedAttributes {
            let messageDigest = Data(messageDigestPrefix + SHA256Digest.hash(digest))
            guard attributes.range(of: messageDigest) != nil, attributes.range(of: Data(contentTypeData)) != nil else { return false }
            message = attributes
        } else {
            message = digest
        }
        let algorithm: PlatformSignatureAlgorithm
        switch record.algorithm {
        case .rsaSHA256: algorithm = .rsaSHA256
        case .ecdsaSHA256: algorithm = .ecdsaSHA256
        }
        return signing.verify(record.signature, of: message, algorithm: algorithm, certificate: certificate)
    }

    private let signing: PlatformCodeSigning
    private let certificate: Data
    private let name: String
    private let service: IsolatedService
    private let lock = NSLock()
    private var verified: [Data] = []

    init?(signing: PlatformCodeSigning, helper url: URL) {
        guard let app = signing.runningIdentity, !app.team.isEmpty, let helper = signing.identity(ofBundleAt: url),
              helper.identifier == Self.serviceBundleID, helper.team == app.team, helper.certificate == app.certificate,
              let service = signing.service(.cmsVerifier, inBundleAt: url, signedAs: helper) else { return nil }
        let fingerprint = LoomPluginPackage.hash(["certificate": app.certificate])
        name = "developer:" + [app.certificateName, app.team, String(fingerprint.prefix(16))].compactMap { $0 }.joined(separator: " · ")
        (self.signing, self.service, certificate) = (signing, service, app.certificate)
    }

    func verify(_ signature: LoomPluginSignature, _ digest: Data) throws -> String {
        let key = Data(SHA256Digest.hash(signature.signature + digest))
        if lock.withLock({ verified.contains(key) }) { return name }
        guard !Thread.isMainThread, let request = LoomCMSRequest(signature: signature.signature, digest: digest, certificate: certificate),
              let record = service.signerRecord(request), Self.accepts(record, digest: digest, certificate: certificate, signing: signing) else {
            throw LoomPluginInstallFailure.localSignature
        }
        lock.withLock {
            guard !verified.contains(key) else { return }
            verified.append(key)
            if verified.count > 32 { verified.removeFirst(verified.count - 32) }
        }
        return name
    }
}
