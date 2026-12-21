#if !APP_STORE
import Foundation
import Security
import CryptoKit

final class UpdateHost {
    let bundle: Bundle

    init(bundle: Bundle) {
        self.bundle = bundle
    }

    var bundlePath: String { bundle.bundlePath }
    var version: String? { bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String }
    var publicKey: String? { bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String }

    static func codeDirectoryHash(_ url: URL) -> String? {
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code, SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let unique = (information as NSDictionary?)?[kSecCodeInfoUnique as String] as? Data, !unique.isEmpty else {
            return nil
        }
        return unique.map { String(format: "%02x", $0) }.joined()
    }
}

@objc private protocol UpdateSignatureBridge {
    func telegramVerifyEd25519(_ signature: Data, data: Data, key: Data) -> Bool
}

enum SignedUpdateFeed {
    static let maximumSize = 8 << 20
    static let productionPublicKey = "1kFPVqhl5OcffO9FgaRP375S+5Lqr6T0mIcXla57QGA="
    private static let marker = Data("<!-- sparkle-signatures:\n".utf8)

    static var publicKey: String {
        return Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? productionPublicKey
    }

    static func content(_ data: Data, publicKey: String, useLegacyVerifier: Bool = false) -> Data? {
        guard data.count <= maximumSize, let range = data.range(of: marker, options: .backwards),
              let trailer = String(data: data[range.upperBound...], encoding: .utf8) else {
            return nil
        }
        let lines = trailer.components(separatedBy: "\n")
        guard lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty,
              Int(lines[1].dropFirst("length: ".count)) == range.lowerBound else {
            return nil
        }
        let content = data.subdata(in: 0 ..< range.lowerBound)
        return verify(content, signature: String(lines[0].dropFirst("edSignature: ".count)), publicKey: publicKey, useLegacyVerifier: useLegacyVerifier) ? content : nil
    }

    static func verify(_ content: Data, signature: String, publicKey: String, useLegacyVerifier: Bool = false) -> Bool {
        guard let key = Data(base64Encoded: publicKey), key.count == 32,
              let signature = Data(base64Encoded: signature), signature.count == 64 else {
            return false
        }
        if #available(macOS 10.15, *), !useLegacyVerifier {
            return (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: content) == true
        }
        let bridge: AnyObject? = NSClassFromString("TelegramUpdateBridge")
        return bridge?.telegramVerifyEd25519?(signature, data: content, key: key) == true
    }
}
#endif
