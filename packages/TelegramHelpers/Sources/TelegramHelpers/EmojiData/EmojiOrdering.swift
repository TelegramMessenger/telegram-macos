import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum EmojiCategory: Int, CaseIterable {
    case people
    case animals
    case food
    case activity
    case travel
    case objects
    case symbols
    case flags
}

enum EmojiOrderingError: Error, Equatable {
    case tooLarge
    case malformed
    case badSignature
    case notNewer
    case categoryCount
    case tooManyEmoji
    case invalidEmoji(String)
    case duplicate(String)
}

public struct EmojiOrdering: Equatable {
    public static let maximumSize = 512 * 1024
    public static let maximumPerCategory = 2000
    public static let maximumTotal = 5000
    public static let maximumExcluded = 1000
    public static let maximumScalars = 16
    public static let publicKey = Data(base64Encoded: "ZG4AcsUsjOsVP/VKNHsxka+w4qPT0TbckpVUvznZDBo=")!

    public let version: Int
    public let categories: [[String]]
    public let excluded: [String]

    public init(version: Int, categories: [[String]], excluded: [String]) {
        self.version = version
        self.categories = categories
        self.excluded = excluded
    }

    public static let bundled = EmojiOrdering(
        version: EmojiOrderingTable.version,
        categories: EmojiOrderingTable.categories.map(EmojiOrdering.split),
        excluded: EmojiOrdering.split(EmojiOrderingTable.excluded)
    )

    static func split(_ value: String) -> [String] {
        return value.split(separator: " ").map(String.init)
    }

    public static func key(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: { $0.value == 0xFE0F }) else { return value }
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars where scalar.value != 0xFE0F {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    public var fingerprint: String {
        var hash: UInt64 = 0xcbf29ce484222325
        func feed(_ items: [String]) {
            for index in items.indices {
                if index > 0 {
                    hash = (hash ^ 0x20) &* 0x100000001b3
                }
                for byte in items[index].utf8 {
                    hash = (hash ^ UInt64(byte)) &* 0x100000001b3
                }
            }
        }
        for category in self.categories {
            feed(category)
            hash = (hash ^ 0x0a) &* 0x100000001b3
        }
        feed(self.excluded)
        return String(format: "%016llx", hash)
    }

    private struct Payload: Decodable {
        let version: Int
        let categories: [String]
        let excluded: String
    }

    public static func verify(data: Data, signature: Data, publicKey: Data) -> Bool {
        #if canImport(CryptoKit)
        if #available(macOS 10.15, *) {
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
                return false
            }
            return key.isValidSignature(signature, for: data)
        }
        #endif
        return false
    }

    public var payload: Data {
        let object: [String: Any] = [
            "version": self.version,
            "categories": self.categories.map { $0.joined(separator: " ") },
            "excluded": self.excluded.joined(separator: " "),
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public static func sign(_ data: Data, privateKey: Data) -> Data? {
        #if canImport(CryptoKit)
        if #available(macOS 10.15, *) {
            guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: privateKey) else {
                return nil
            }
            return try? key.signature(for: data)
        }
        #endif
        return nil
    }

    public static func remote(data: Data, signature: Data, publicKey: Data = EmojiOrdering.publicKey, newerThan minimumVersion: Int) throws -> EmojiOrdering {
        guard data.count <= maximumSize else {
            throw EmojiOrderingError.tooLarge
        }
        guard verify(data: data, signature: signature, publicKey: publicKey) else {
            throw EmojiOrderingError.badSignature
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw EmojiOrderingError.malformed
        }
        guard payload.version > minimumVersion else {
            throw EmojiOrderingError.notNewer
        }
        let ordering = EmojiOrdering(version: payload.version, categories: payload.categories.map(split), excluded: split(payload.excluded))
        try ordering.validate()
        return ordering
    }

    public func validate() throws {
        guard self.categories.count == EmojiCategory.allCases.count else {
            throw EmojiOrderingError.categoryCount
        }
        guard self.categories.allSatisfy({ $0.count <= EmojiOrdering.maximumPerCategory }), self.categories.reduce(0, { $0 + $1.count }) <= EmojiOrdering.maximumTotal, self.excluded.count <= EmojiOrdering.maximumExcluded else {
            throw EmojiOrderingError.tooManyEmoji
        }
        var seen = Set<String>()
        for value in self.categories.joined() + self.excluded {
            guard EmojiOrdering.isEmojiSequence(value) else {
                throw EmojiOrderingError.invalidEmoji(value)
            }
            guard seen.insert(EmojiOrdering.key(value)).inserted else {
                throw EmojiOrderingError.duplicate(value)
            }
        }
    }

    public static func isEmojiSequence(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= maximumScalars else {
            return false
        }
        let isKeycap = scalars.count >= 2 && scalars.last?.value == 0x20E3
        var pictographs = 0
        for (index, scalar) in scalars.enumerated() {
            let v = scalar.value
            switch v {
            case 0x200D, 0xFE0F:
                if index == 0 {
                    return false
                }
            case 0x20E3:
                if !isKeycap || index != scalars.count - 1 {
                    return false
                }
            case 0x23, 0x2A, 0x30 ... 0x39:
                if !isKeycap || index != 0 {
                    return false
                }
                pictographs += 1
            case 0x1F3FB ... 0x1F3FF:
                if index == 0 && scalars.count > 1 {
                    return false
                }
                pictographs += 1
            case 0xE0020 ... 0xE007F:
                if index == 0 {
                    return false
                }
            default:
                if isPictographic(v) {
                    pictographs += 1
                } else {
                    return false
                }
            }
        }
        return pictographs > 0
    }

    static func isPictographic(_ v: UInt32) -> Bool {
        switch v {
        case 0xA9, 0xAE, 0x203C, 0x2049, 0x2122, 0x2139, 0x2194 ... 0x2199, 0x21A9, 0x21AA, 0x231A, 0x231B, 0x2328, 0x23CF, 0x23E9 ... 0x23F3, 0x23F8 ... 0x23FA, 0x24C2, 0x25AA, 0x25AB, 0x25B6, 0x25C0, 0x25FB ... 0x25FE, 0x2600 ... 0x27BF, 0x2934, 0x2935, 0x2B05 ... 0x2B07, 0x2B1B, 0x2B1C, 0x2B50, 0x2B55, 0x3030, 0x303D, 0x3297, 0x3299, 0x1F000 ... 0x1FAFF:
            return true
        default:
            return false
        }
    }
}
