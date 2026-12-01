import Foundation

public struct AgentAvatar: Codable, Equatable {
    public static let animals = ["🦊", "🐼", "🐨", "🐯", "🦁", "🐸", "🐵", "🐧", "🦉", "🐙", "🦄", "🐝", "🐢", "🦋", "🐳", "🦖", "🐰", "🐻", "🦝", "🐶", "🐱", "🦜", "🦒", "🦔"]
    public static let groupEmoji = ["🫧", "🪐", "🌈", "🎪", "🧩", "🚀", "🌋", "🎡"]
    public static let palettes = 12
    public static let shapes = 6
    public static let maximumEmojiBytes = 16

    public var emoji: String
    public var palette: Int
    public var shape: Int

    private enum CodingKeys: String, CodingKey {
        case emoji
        case palette
        case shape
    }

    public init(from decoder: Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        emoji = (try? container?.decodeIfPresent(String.self, forKey: .emoji)).flatMap { $0 } ?? ""
        palette = min(max((try? container?.decodeIfPresent(Int.self, forKey: .palette)).flatMap { $0 } ?? 0, 0), AgentAvatar.palettes - 1)
        shape = min(max((try? container?.decodeIfPresent(Int.self, forKey: .shape)).flatMap { $0 } ?? 0, 0), AgentAvatar.shapes - 1)
    }

    public var isValid: Bool {
        return AgentAvatar.isValidEmoji(emoji)
    }

    public init(emoji: String, palette: Int, shape: Int) {
        self.emoji = emoji
        self.palette = palette
        self.shape = shape
    }

    public static func `default`(for id: Int, group: Bool = false) -> AgentAvatar {
        let set = group ? groupEmoji : animals
        let index = abs(id)
        return AgentAvatar(emoji: set[(index * 7) % set.count], palette: index % palettes, shape: (index / 3) % shapes)
    }

    public var json: [String: Any] {
        return ["emoji": emoji, "palette": palette, "shape": shape]
    }

    public static func isValidEmoji(_ emoji: String) -> Bool {
        return emoji.count == 1 && emoji.utf8.count <= maximumEmojiBytes && !emoji.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
    }

    public static func parse(_ value: Any?) -> Result<AgentAvatar?, HarnessFailure> {
        guard let value, !(value is NSNull) else {
            return .success(nil)
        }
        guard let object = value as? [String: Any] else {
            return .failure(HarnessFailure("avatar must be {\"emoji\", \"palette\", \"shape\"}"))
        }
        let emoji = (object["emoji"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidEmoji(emoji) else {
            return .failure(HarnessFailure("the avatar needs exactly one emoji"))
        }
        let palette = (object["palette"] as? NSNumber)?.intValue ?? 0
        let shape = (object["shape"] as? NSNumber)?.intValue ?? 0
        return .success(AgentAvatar(emoji: emoji, palette: min(max(palette, 0), palettes - 1), shape: min(max(shape, 0), shapes - 1)))
    }
}
