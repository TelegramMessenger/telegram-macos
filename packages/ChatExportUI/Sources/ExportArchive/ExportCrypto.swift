import Foundation
import TelegramRust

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
    static let encryptionKeyLabel: [UInt8] = Array("TGX1 encryption key".utf8)
    static let authenticationKeyLabel: [UInt8] = Array("TGX1 authentication key".utf8)
    static let checkLabel: [UInt8] = Array("TGX1 password check".utf8)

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

    static func deriveKeys(password: String, salt: [UInt8], iterations: Int) throws -> ExportKeys {
        let normalized = password.precomposedStringWithCanonicalMapping
        guard !normalized.isEmpty, !salt.isEmpty, iterations > 0, iterations <= Int(UInt32.max) else {
            throw ExportArchiveError.invalidPassword
        }
        var input: [UInt8] = []
        ExportWire.appendString(normalized, to: &input)
        input.append(contentsOf: salt)
        var output = [UInt8](repeating: 0, count: 64)
        guard telegram_export_crypto_derive(UInt64(iterations), input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else {
            throw ExportArchiveError.invalidPassword
        }
        return ExportKeys(encryption: Array(output[0 ..< 32]), authentication: Array(output[32 ..< 64]))
    }

    static func expand(master: [UInt8], label: [UInt8]) -> [UInt8] {
        hmac(key: master, [MessagePart(label + [1])])
    }

    static func ctr(key: [UInt8], iv: [UInt8], input: [UInt8], count: Int) throws -> [UInt8] {
        precondition(count >= 0 && count <= input.count && iv.count == ivLength && key.count == 32)
        guard count > 0 else { return [] }
        var payload: [UInt8] = []
        payload.reserveCapacity(48 + count)
        payload.append(contentsOf: key)
        payload.append(contentsOf: iv)
        payload.append(contentsOf: input[0 ..< count])
        guard let output = telegram_export_crypto_ctr(0, payload, payload.count).bytes else {
            throw ExportArchiveError.crypto(-1)
        }
        return output
    }

    static func hmac(key: [UInt8], _ parts: [MessagePart]) -> [UInt8] {
        var input: [UInt8] = []
        ExportWire.appendBytes(key, to: &input)
        for part in parts where part.count > 0 {
            input.append(contentsOf: part.bytes[0 ..< part.count])
        }
        var output = [UInt8](repeating: 0, count: 32)
        _ = telegram_export_crypto_hmac(0, input, input.count, &output, output.count)
        return output
    }

    static func header(exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool) -> [UInt8] {
        precondition(exportId.count == exportIdLength && fileId.count == fileIdLength && index >= 0 && index <= Int(UInt32.max))
        let value = UInt32(index)
        return magic + exportId + fileId + [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff), isLast ? 1 : 0]
    }

    static func seal(_ plaintext: [UInt8], count: Int? = nil, keys: ExportKeys, exportId: [UInt8], fileId: [UInt8], index: Int, isLast: Bool, nonce: [UInt8]? = nil) throws -> [UInt8] {
        let length = count ?? plaintext.count
        precondition(length >= 0 && length <= plaintext.count)
        guard length <= maximumChunkSize, index >= 0, index <= Int(UInt32.max) else {
            throw ExportArchiveError.crypto(-1)
        }
        let prefix = try nonce ?? ExportPassword.secureRandomBytes(8)
        precondition(prefix.count == 8 && keys.encryption.count == 32 && keys.authentication.count == 32 && exportId.count == exportIdLength && fileId.count == fileIdLength)
        var input: [UInt8] = []
        input.reserveCapacity(101 + length)
        input.append(contentsOf: keys.encryption)
        input.append(contentsOf: keys.authentication)
        input.append(contentsOf: exportId)
        input.append(contentsOf: fileId)
        ExportWire.appendU32(UInt32(index), to: &input)
        input.append(isLast ? 1 : 0)
        input.append(contentsOf: prefix)
        input.append(contentsOf: plaintext[0 ..< length])
        guard let output = telegram_export_crypto_seal(0, input, input.count).bytes else {
            throw ExportArchiveError.crypto(-1)
        }
        return output
    }

    static func passwordCheck(keys: ExportKeys, exportId: [UInt8]) -> [UInt8] {
        var input = keys.authentication
        input.append(contentsOf: exportId)
        var output = [UInt8](repeating: 0, count: 32)
        _ = telegram_export_crypto_password_check(0, input, input.count, &output, output.count)
        return output
    }

    static func chunkScript(fileId: String, index: Int, sealed: [UInt8]) -> [UInt8] {
        var input: [UInt8] = []
        ExportWire.appendString(fileId, to: &input)
        input.append(contentsOf: sealed)
        return telegram_export_crypto_chunk_script(UInt64(index), input, input.count).bytes ?? []
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}
