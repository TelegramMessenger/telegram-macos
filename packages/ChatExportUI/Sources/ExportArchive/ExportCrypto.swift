import Foundation
import CommonCrypto

public struct ExportKeys {
    let encryption: [UInt8]
    let authentication: [UInt8]
}

enum ExportCrypto {
    static let magic: [UInt8] = Array("TGX1".utf8)
    static let ivLength = 16
    static let tagLength = 32
    static let overhead = ivLength + tagLength
    static let saltLength = 16
    static let exportIdLength = 16
    static let fileIdLength = 8
    static let headerLength = magic.count + exportIdLength + fileIdLength + 4 + 1
    static let maximumChunkSize = 1 << 30

    static func deriveKeys(password: String, salt: [UInt8], iterations: Int) throws -> ExportKeys {
        let passwordBytes = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        guard !passwordBytes.isEmpty, !salt.isEmpty, iterations > 0, iterations <= Int(UInt32.max) else {
            throw ExportArchiveError.invalidPassword
        }
        var derived = [UInt8](repeating: 0, count: 32)
        defer {
            for index in derived.indices {
                derived[index] = 0
            }
        }
        let status = passwordBytes.withUnsafeBufferPointer { passwordBuffer in
            salt.withUnsafeBufferPointer { saltBuffer in
                derived.withUnsafeMutableBufferPointer { output in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBuffer.baseAddress, passwordBuffer.count, saltBuffer.baseAddress, saltBuffer.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), output.baseAddress, output.count)
                }
            }
        }
        guard status == Int32(kCCSuccess) else {
            throw ExportArchiveError.crypto(status)
        }
        return ExportKeys(encryption: expand(master: derived, label: encryptionKeyLabel), authentication: expand(master: derived, label: authenticationKeyLabel))
    }

    static let encryptionKeyLabel: [UInt8] = Array("TGX1 encryption key".utf8)
    static let authenticationKeyLabel: [UInt8] = Array("TGX1 authentication key".utf8)

    static func expand(master: [UInt8], label: [UInt8]) -> [UInt8] {
        let info = label + [1]
        return info.withUnsafeBytes { hmac(key: master, [$0]) }
    }

    static func ctr(key: [UInt8], iv: [UInt8], input: UnsafeRawBufferPointer, output: UnsafeMutableRawBufferPointer) throws {
        precondition(output.count >= input.count && iv.count == ivLength && key.count == kCCKeySizeAES256)
        guard input.count > 0 else {
            return
        }
        var cryptor: CCCryptorRef?
        var status = CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), iv, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        guard status == Int32(kCCSuccess), let cryptor = cryptor else {
            throw ExportArchiveError.crypto(status)
        }
        defer {
            CCCryptorRelease(cryptor)
        }
        var moved = 0
        status = CCCryptorUpdate(cryptor, input.baseAddress, input.count, output.baseAddress, output.count, &moved)
        guard status == Int32(kCCSuccess), moved == input.count else {
            throw ExportArchiveError.crypto(status)
        }
    }

    static func hmac(key: [UInt8], _ parts: [UnsafeRawBufferPointer]) -> [UInt8] {
        var context = CCHmacContext()
        CCHmacInit(&context, CCHmacAlgorithm(kCCHmacAlgSHA256), key, key.count)
        for part in parts where part.count > 0 {
            CCHmacUpdate(&context, part.baseAddress, part.count)
        }
        var mac = [UInt8](repeating: 0, count: tagLength)
        CCHmacFinal(&context, &mac)
        return mac
    }

    static func header(exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool) -> [UInt8] {
        precondition(exportId.count == exportIdLength && fileId.count == fileIdLength && index >= 0 && index <= Int(UInt32.max))
        let value = UInt32(index)
        return magic + exportId + fileId + [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff), isLast ? 1 : 0]
    }

    static func seal(_ plaintext: UnsafeRawBufferPointer, keys: ExportKeys, exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool, nonce: [UInt8]? = nil) throws -> [UInt8] {
        guard plaintext.count <= maximumChunkSize else {
            throw ExportArchiveError.crypto(-1)
        }
        let prefix = try nonce ?? ExportPassword.secureRandomBytes(8)
        precondition(prefix.count == 8)
        let iv = prefix + [UInt8](repeating: 0, count: 8)
        let bodyLength = ivLength + plaintext.count
        var output = [UInt8](repeating: 0, count: bodyLength + tagLength)
        output.replaceSubrange(0 ..< ivLength, with: iv)
        try output.withUnsafeMutableBytes { buffer in
            try ctr(key: keys.encryption, iv: iv, input: plaintext, output: UnsafeMutableRawBufferPointer(rebasing: buffer[ivLength ..< bodyLength]))
        }
        let context = header(exportId: exportId, fileId: fileId, index: index, isLast: isLast)
        let tag = context.withUnsafeBytes { contextBuffer in
            output.withUnsafeBytes { body in
                hmac(key: keys.authentication, [contextBuffer, UnsafeRawBufferPointer(rebasing: body[0 ..< bodyLength])])
            }
        }
        output.replaceSubrange(bodyLength ..< bodyLength + tagLength, with: tag)
        return output
    }

    static func open(_ sealed: [UInt8], keys: ExportKeys, exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool) throws -> [UInt8] {
        guard sealed.count >= overhead else {
            throw ExportArchiveError.crypto(-2)
        }
        let bodyLength = sealed.count - tagLength
        let context = header(exportId: exportId, fileId: fileId, index: index, isLast: isLast)
        let expected = context.withUnsafeBytes { contextBuffer in
            sealed.withUnsafeBytes { body in
                hmac(key: keys.authentication, [contextBuffer, UnsafeRawBufferPointer(rebasing: body[0 ..< bodyLength])])
            }
        }
        let matches = expected.withUnsafeBytes { left in
            sealed.withUnsafeBytes { right in
                timingsafe_bcmp(left.baseAddress, right.baseAddress! + bodyLength, tagLength) == 0
            }
        }
        guard matches, sealed[8 ..< ivLength].allSatisfy({ $0 == 0 }) else {
            throw ExportArchiveError.crypto(-3)
        }
        let iv = Array(sealed[0 ..< ivLength])
        var plaintext = [UInt8](repeating: 0, count: bodyLength - ivLength)
        try sealed.withUnsafeBytes { body in
            try plaintext.withUnsafeMutableBytes { output in
                try ctr(key: keys.encryption, iv: iv, input: UnsafeRawBufferPointer(rebasing: body[ivLength ..< bodyLength]), output: output)
            }
        }
        return plaintext
    }

    static let checkLabel: [UInt8] = Array("TGX1 password check".utf8)

    static func passwordCheck(keys: ExportKeys, exportId: [UInt8]) -> [UInt8] {
        let input = checkLabel + exportId
        return input.withUnsafeBytes { buffer in
            hmac(key: keys.authentication, [buffer])
        }
    }

    static func chunkScript(fileId: String, index: Int, sealed: [UInt8]) -> Data {
        var script = Data("tgx(\"\(fileId)\",\(index),\"".utf8)
        script.append(Data(sealed).base64EncodedData())
        script.append(contentsOf: Array("\");\n".utf8))
        return script
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var output = [UInt8]()
        output.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            output.append(digits[Int(byte >> 4)])
            output.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: output, as: UTF8.self)
    }
}
