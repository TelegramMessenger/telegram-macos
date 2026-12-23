import CommonCrypto
import Foundation
import Security

public enum MacCodeSignature {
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

    public static func certificateDigest(_ certificates: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = CC_SHA1([UInt8](certificates), CC_LONG(certificates.count), &digest)
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }
}
