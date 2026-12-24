import ClientNative
import CommonCrypto
import Foundation

public enum CryptoError: Error {
    case incorrectParameterSize
    case authenticationFailure
    case unavailable
}

public final class SymmetricKey {
    fileprivate var bytes: [UInt8]

    public init(data: Data) {
        self.bytes = [UInt8](data)
    }

    fileprivate init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    public var data: Data {
        return Data(self.bytes)
    }

    deinit {
        pc_wipe(&self.bytes, self.bytes.count)
    }
}

public protocol HashFunction {
    static func hash(data: Data) -> Data
    static func authenticationCode(for data: Data, using key: SymmetricKey) -> Data
    static func derivedKey(from key: SymmetricKey, salt: Data, info: Data, count: Int) -> SymmetricKey
}

public enum SHA256: HashFunction {
    public static let byteCount = 32

    public static func hash(data: Data) -> Data {
        var result = [UInt8](repeating: 0, count: self.byteCount)
        guard let state = pc_hash_create(2) else {
            preconditionFailure("SHA-256 is missing")
        }
        pc_hash_update(state, [UInt8](data), data.count)
        pc_hash_finish(state, &result)
        return Data(result)
    }

    public static func authenticationCode(for data: Data, using key: SymmetricKey) -> Data {
        var message = [UInt8](data)
        var result = [UInt8](repeating: 0, count: self.byteCount)
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), key.bytes, key.bytes.count, message, message.count, &result)
        pc_wipe(&message, message.count)
        return Data(result)
    }

    public static func derivedKey(from key: SymmetricKey, salt: Data, info: Data, count: Int) -> SymmetricKey {
        var result = [UInt8](repeating: 0, count: count)
        guard pc_hkdf_sha256(key.bytes, key.bytes.count, [UInt8](salt), salt.count, [UInt8](info), info.count, &result, count) else {
            preconditionFailure("The derived key is too long")
        }
        return SymmetricKey(result)
    }
}

public enum HMAC<Hash: HashFunction> {
    public static func authenticationCode(for data: Data, using key: SymmetricKey) -> Data {
        return Hash.authenticationCode(for: data, using: key)
    }
}

public enum HKDF<Hash: HashFunction> {
    public static func deriveKey(inputKeyMaterial: SymmetricKey, salt: Data, info: Data, outputByteCount: Int) -> SymmetricKey {
        return Hash.derivedKey(from: inputKeyMaterial, salt: salt, info: info, count: outputByteCount)
    }
}

public enum AES {
    public enum GCM {
        fileprivate static let nonceLength = 12
        fileprivate static let tagLength = 16

        public struct Nonce {
            fileprivate let bytes: [UInt8]

            public init(data: Data) throws {
                guard data.count == nonceLength else {
                    throw CryptoError.incorrectParameterSize
                }
                self.bytes = [UInt8](data)
            }
        }

        public struct SealedBox {
            fileprivate let nonce: Nonce
            fileprivate let ciphertext: [UInt8]
            fileprivate let tag: [UInt8]

            public init(combined: Data) throws {
                guard combined.count >= nonceLength + tagLength else {
                    throw CryptoError.incorrectParameterSize
                }
                self.nonce = try Nonce(data: combined.prefix(nonceLength))
                self.ciphertext = [UInt8](combined.dropFirst(nonceLength).dropLast(tagLength))
                self.tag = [UInt8](combined.suffix(tagLength))
            }

            fileprivate init(nonce: Nonce, ciphertext: [UInt8], tag: [UInt8]) {
                self.nonce = nonce
                self.ciphertext = ciphertext
                self.tag = tag
            }

            public var combined: Data? {
                return Data(self.nonce.bytes + self.ciphertext + self.tag)
            }
        }

        public static func seal(_ message: Data, using key: SymmetricKey, nonce: Nonce, authenticating context: Data) throws -> SealedBox {
            var bytes = [UInt8](message)
            var tag = [UInt8](repeating: 0, count: tagLength)
            guard key.bytes.count == 32 else {
                throw CryptoError.incorrectParameterSize
            }
            guard pc_aes_gcm_seal(key.bytes, key.bytes.count, nonce.bytes, nonce.bytes.count, [UInt8](context), context.count, &bytes, bytes.count, &tag) else {
                throw CryptoError.unavailable
            }
            return SealedBox(nonce: nonce, ciphertext: bytes, tag: tag)
        }

        public static func open(_ box: SealedBox, using key: SymmetricKey, authenticating context: Data) throws -> Data {
            var bytes = box.ciphertext
            guard key.bytes.count == 32 else {
                throw CryptoError.incorrectParameterSize
            }
            guard pc_aes_gcm_open(key.bytes, key.bytes.count, box.nonce.bytes, box.nonce.bytes.count, [UInt8](context), context.count, &bytes, bytes.count, box.tag) else {
                throw CryptoError.authenticationFailure
            }
            defer {
                pc_wipe(&bytes, bytes.count)
            }
            return Data(bytes)
        }
    }
}
