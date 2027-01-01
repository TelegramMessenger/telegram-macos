import ContentDigest
import Foundation
import TelegramRust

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
    case invalid
}

public struct EmojiOrdering: Equatable, Decodable {
    public static let maximumSize = 512 * 1024
    public static let publicKey = Data(base64Encoded: "ZG4AcsUsjOsVP/VKNHsxka+w4qPT0TbckpVUvznZDBo=")!

    public let version: Int
    public let categories: [String]
    public let excluded: String

    public static let bundled: EmojiOrdering = {
        var reply = TelegramRustReader(telegram_emoji_glyphs_sequences(2, [], 0).bytes ?? [])
        let version = reply.u32().map(Int.init) ?? 0
        let categories = (0 ..< (reply.items(of: 4) ?? 0)).compactMap { _ in reply.string() }
        return EmojiOrdering(version: version, categories: categories, excluded: reply.string() ?? "")
    }()

    var wire: [UInt8] {
        var output = [UInt8]()
        output.append(littleEndian: UInt32(clamping: categories.count))
        for row in categories + [excluded] { output.append(counted: row.utf8) }
        return output
    }

    public var fingerprint: String {
        let input = self.wire
        return String(decoding: telegram_emoji_panel(1, input, input.count).bytes ?? [], as: UTF8.self)
    }

    public static func verify(data: Data, signature: Data, publicKey: Data) -> Bool {
        return Ed25519.isValidSignature(signature, for: data, publicKey: publicKey)
    }

    public var payload: Data {
        let object: [String: Any] = ["version": self.version, "categories": self.categories, "excluded": self.excluded]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public static func remote(data: Data, signature: Data, publicKey: Data = EmojiOrdering.publicKey, newerThan minimumVersion: Int) throws -> EmojiOrdering {
        guard data.count <= maximumSize else {
            throw EmojiOrderingError.tooLarge
        }
        guard verify(data: data, signature: signature, publicKey: publicKey) else {
            throw EmojiOrderingError.badSignature
        }
        guard let ordering = try? JSONDecoder().decode(EmojiOrdering.self, from: data) else {
            throw EmojiOrderingError.malformed
        }
        guard ordering.version > minimumVersion else {
            throw EmojiOrderingError.notNewer
        }
        try ordering.validate()
        return ordering
    }

    public func validate() throws {
        let input = self.wire
        guard telegram_emoji_panel(2, input, input.count).bytes != nil else {
            throw EmojiOrderingError.invalid
        }
    }
}
