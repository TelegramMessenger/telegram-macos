import ContentDigest
import Foundation

struct ExportKeys {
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
    static let maximumChunkSize = 1 << 30

    static func deriveKeys(password: String, salt: [UInt8], iterations: Int) throws -> ExportKeys {
        let passwordBytes = Array(password.precomposedStringWithCanonicalMapping.utf8)
        guard !passwordBytes.isEmpty, !salt.isEmpty, iterations > 0, iterations <= Int(UInt32.max) else {
            throw ExportArchiveError.invalidPassword
        }
        var derived = SHA256MAC(key: passwordBytes).stretch(salt: salt, iterations: iterations)
        defer {
            for index in derived.indices {
                derived[index] = 0
            }
        }
        return ExportKeys(encryption: expand(master: derived, label: encryptionKeyLabel), authentication: expand(master: derived, label: authenticationKeyLabel))
    }

    static let encryptionKeyLabel: [UInt8] = Array("TGX1 encryption key".utf8)
    static let authenticationKeyLabel: [UInt8] = Array("TGX1 authentication key".utf8)

    static func expand(master: [UInt8], label: [UInt8]) -> [UInt8] {
        let info = label + [1]
        return hmac(key: master, [MessagePart(info)])
    }

    struct MessagePart {
        let bytes: [UInt8]
        let count: Int

        init(_ bytes: [UInt8], count: Int? = nil) {
            let length = count ?? bytes.count
            precondition(length >= 0 && length <= bytes.count)
            self.bytes = bytes
            self.count = length
        }
    }

    static func ctr(key: [UInt8], iv: [UInt8], input: [UInt8], count: Int) throws -> [UInt8] {
        precondition(count >= 0 && count <= input.count && iv.count == ivLength && key.count == AES256.keyLength)
        guard count > 0 else {
            return []
        }
        var output = [UInt8](repeating: 0, count: count)
        guard AES256.applyCounterMode(key: key, counter: iv, input: input, count: count, output: &output) else {
            throw ExportArchiveError.crypto(-1)
        }
        return output
    }

    static func hmac(key: [UInt8], _ parts: [MessagePart]) -> [UInt8] {
        var mac = SHA256MAC(key: key)
        for part in parts where part.count > 0 {
            mac.update(part.count == part.bytes.count ? part.bytes : Array(part.bytes[0 ..< part.count]))
        }
        return mac.finalize()
    }

    static func header(exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool) -> [UInt8] {
        precondition(exportId.count == exportIdLength && fileId.count == fileIdLength && index >= 0 && index <= Int(UInt32.max))
        let value = UInt32(index)
        return magic + exportId + fileId + [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff), isLast ? 1 : 0]
    }

    static func seal(_ plaintext: [UInt8], count: Int? = nil, keys: ExportKeys, exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool, nonce: [UInt8]? = nil) throws -> [UInt8] {
        let length = count ?? plaintext.count
        precondition(length >= 0 && length <= plaintext.count)
        guard length <= maximumChunkSize else {
            throw ExportArchiveError.crypto(-1)
        }
        let prefix = try nonce ?? ExportPassword.secureRandomBytes(8)
        precondition(prefix.count == 8)
        let iv = prefix + [UInt8](repeating: 0, count: 8)
        var output = iv
        output.reserveCapacity(ivLength + length + tagLength)
        output.append(contentsOf: try ctr(key: keys.encryption, iv: iv, input: plaintext, count: length))
        let context = header(exportId: exportId, fileId: fileId, index: index, isLast: isLast)
        let tag = hmac(key: keys.authentication, [MessagePart(context), MessagePart(output)])
        output.append(contentsOf: tag)
        return output
    }

    static let checkLabel: [UInt8] = Array("TGX1 password check".utf8)

    static func passwordCheck(keys: ExportKeys, exportId: [UInt8]) -> [UInt8] {
        let input = checkLabel + exportId
        return hmac(key: keys.authentication, [MessagePart(input)])
    }

    static func chunkScript(fileId: String, index: Int, sealed: [UInt8]) -> [UInt8] {
        let encoded = Data(sealed).base64EncodedData()
        var script = Array("tgx(\"\(fileId)\",\(index),\"".utf8)
        script.reserveCapacity(script.count + encoded.count + 4)
        script.append(contentsOf: encoded)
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

private extension SHA256MAC {
    func stretch(salt: [UInt8], iterations: Int) -> [UInt8] {
        var block = authenticate(salt + [0, 0, 0, 1])
        var derived = block
        for _ in 1 ..< iterations {
            block = authenticate(block)
            for index in derived.indices {
                derived[index] ^= block[index]
            }
        }
        return derived
    }
}
