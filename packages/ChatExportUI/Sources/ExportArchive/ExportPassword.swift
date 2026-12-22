import Foundation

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

    public static func secureRandomBytes(_ count: Int) throws -> [UInt8] {
        guard count > 0 else {
            return []
        }
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: count)
        var index = 0
        while index < count {
            var value = generator.next()
            for _ in 0 ..< 8 where index < count {
                bytes[index] = UInt8(truncatingIfNeeded: value)
                value >>= 8
                index += 1
            }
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
}
