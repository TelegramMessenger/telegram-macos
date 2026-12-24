import Foundation
import FoundationUtils
import Postbox
import TelegramCore

struct ClientFormattedText: Equatable {
    let text: String
    let entities: [MessageTextEntity]
}

enum ClientFormatting {
    static let maxMessageLength = 4096
    private static let hashtag = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_#/&])#(?=[\p{N}_]*\p{L})[\p{L}\p{N}_]{1,64}"#)

    static func tagged(_ part: ClientFormattedText) -> ClientFormattedText {
        let found = hashtag?.matches(in: part.text, range: NSRange(location: 0, length: part.text.utf16.count)).compactMap { Range($0.range) } ?? []
        let closed = part.entities.filter {
            switch $0.type {
            case .Code, .Pre, .Url, .TextUrl, .TextMention, .Hashtag: return true
            default: return false
            }
        }
        let tags = found.filter { range in !closed.contains { $0.range.overlaps(range) } }
        return tags.isEmpty ? part : ClientFormattedText(text: part.text, entities: (part.entities + tags.map { MessageTextEntity(range: $0, type: .Hashtag) }).sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    static func split(_ formatted: ClientFormattedText, limit: Int = maxMessageLength) -> [ClientFormattedText] {
        var end = 0
        return cut_long_message(formatted.text, limit).compactMap { part in
            let start = end + part.prefix { $0.isWhitespace }.utf16.count, text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            end += part.utf16.count
            let shown = start ..< start + text.utf16.count
            return text.isEmpty ? nil : ClientFormattedText(text: text, entities: formatted.entities.compactMap {
                let range = $0.range.clamped(to: shown)
                return range.isEmpty ? nil : MessageTextEntity(range: range.lowerBound - start ..< range.upperBound - start, type: $0.type)
            })
        }
    }
}
