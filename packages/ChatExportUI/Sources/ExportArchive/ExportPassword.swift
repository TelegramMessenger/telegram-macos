import Foundation
import Security

public enum ExportPassword {
    public static let uppercase: [UInt8] = Array("ABCDEFGHJKLMNPQRSTUVWXYZ".utf8)
    public static let lowercase: [UInt8] = Array("abcdefghijkmnpqrstuvwxyz".utf8)
    public static let digits: [UInt8] = Array("23456789".utf8)
    public static let symbols: [UInt8] = Array("!%*+-=?".utf8)
    public static let alphabet: [UInt8] = uppercase + lowercase + digits + symbols
    public static let length = 10

    static var classes: [[UInt8]] {
        return [uppercase, lowercase, digits, symbols]
    }

    static var samplingLimit: Int {
        return 256 - 256 % alphabet.count
    }

    public static var validPasswordCount: Double {
        let sizes = classes.map { $0.count }
        var total = 0.0
        for mask in 0 ..< (1 << sizes.count) {
            var excluded = 0
            var bits = 0
            for (index, size) in sizes.enumerated() where mask & (1 << index) != 0 {
                excluded += size
                bits += 1
            }
            let term = pow(Double(alphabet.count - excluded), Double(length))
            total += bits % 2 == 0 ? term : -term
        }
        return total
    }

    public static var entropyBits: Double {
        return log2(validPasswordCount)
    }

    public static func secureRandomBytes(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBytes { buffer -> Int32 in
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw ExportArchiveError.randomUnavailable(status)
        }
        return bytes
    }

    public static func generate() throws -> String {
        return try generate(randomBytes: secureRandomBytes)
    }

    static func generate(randomBytes: (Int) throws -> [UInt8], maximumAttempts: Int = 1000) throws -> String {
        let limit = samplingLimit
        var output = [UInt8](repeating: 0, count: length)
        defer {
            for index in output.indices {
                output[index] = 0
            }
        }
        for _ in 0 ..< maximumAttempts {
            var filled = 0
            while filled < length {
                var batch = try randomBytes(length * 2)
                for byte in batch where filled < length && Int(byte) < limit {
                    output[filled] = alphabet[Int(byte) % alphabet.count]
                    filled += 1
                }
                for index in batch.indices {
                    batch[index] = 0
                }
            }
            if containsEveryClass(output) {
                return String(decoding: output, as: UTF8.self)
            }
        }
        throw ExportArchiveError.randomUnavailable(-1)
    }

    static func containsEveryClass(_ bytes: [UInt8]) -> Bool {
        return classes.allSatisfy { group in bytes.contains(where: { group.contains($0) }) }
    }

    public static func isWellFormed(_ password: String) -> Bool {
        let bytes = Array(password.utf8)
        return bytes.count == length && bytes.allSatisfy { alphabet.contains($0) } && containsEveryClass(bytes)
    }
}
