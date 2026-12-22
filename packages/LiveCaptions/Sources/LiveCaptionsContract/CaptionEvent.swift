import Foundation

public struct CaptionWord: Equatable, Codable, Sendable {
    public let text: String
    public let start: Float
    public let end: Float
    public let join: Bool

    public init(text: String, start: Float, end: Float, join: Bool) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    private enum CodingKeys: String, CodingKey {
        case text, start, end, join
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decode(String.self, forKey: .text)
        self.start = try container.decodeIfPresent(Float.self, forKey: .start) ?? 0
        self.end = try container.decodeIfPresent(Float.self, forKey: .end) ?? 0
        self.join = try container.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

public enum CaptionEvent: Equatable, Sendable {
    case commit([CaptionWord])
    case partial(open: [CaptionWord], tail: [CaptionWord])
    case language(String)
    case endOfTurn(at: Float, probability: Float)
}

extension CaptionEvent: Decodable {
    private enum CodingKeys: String, CodingKey {
        case type, words, open, tail, lang, at, p
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "commit":
            self = .commit(try container.decodeIfPresent([CaptionWord].self, forKey: .words) ?? [])
        case "partial":
            self = .partial(open: try container.decodeIfPresent([CaptionWord].self, forKey: .open) ?? [], tail: try container.decodeIfPresent([CaptionWord].self, forKey: .tail) ?? [])
        case "language":
            self = .language(try container.decode(String.self, forKey: .lang))
        case "eou":
            self = .endOfTurn(at: try container.decodeIfPresent(Float.self, forKey: .at) ?? 0, probability: try container.decodeIfPresent(Float.self, forKey: .p) ?? 0)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "unknown event")
        }
    }

    public static func decodeList(_ data: Data) -> [CaptionEvent] {
        guard !data.isEmpty, let list = try? JSONDecoder().decode([LossyEvent].self, from: data) else {
            return []
        }
        return list.compactMap(\.event)
    }

    private struct LossyEvent: Decodable {
        let event: CaptionEvent?

        init(from decoder: Decoder) throws {
            self.event = try? CaptionEvent(from: decoder)
        }
    }
}

public enum CaptionText {
    public static func append(_ words: [CaptionWord], to text: inout String) {
        for word in words {
            if !text.isEmpty && !word.join {
                text.append(" ")
            }
            text.append(word.text)
        }
    }

    public static func join(_ words: [CaptionWord]) -> String {
        var text = ""
        append(words, to: &text)
        return text
    }
}
