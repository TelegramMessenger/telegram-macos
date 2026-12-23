import Foundation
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
        guard limit > 0 else { return [formatted] }
        let text = formatted.text
        let utf16 = text.utf16
        if utf16.count <= limit {
            return [formatted]
        }

        var parts: [ClientFormattedText] = []
        var start = text.startIndex
        var startOffset = 0

        while start < text.endIndex {
            let remaining = utf16.distance(from: start, to: text.endIndex)
            let end: String.Index
            let endOffset: Int

            if remaining <= limit {
                end = text.endIndex
                endOffset = startOffset + remaining
            } else {
                var maxEnd = start
                while maxEnd < text.endIndex {
                    let next = text.index(after: maxEnd)
                    let nextOffset = startOffset + utf16.distance(from: start, to: next)
                    if nextOffset - startOffset > limit {
                        if maxEnd == start {
                            maxEnd = next
                        }
                        break
                    }
                    maxEnd = next
                }

                let chosen = preferredBreak(in: text, from: start, to: maxEnd) ?? maxEnd
                end = chosen
                endOffset = startOffset + utf16.distance(from: start, to: chosen)
            }

            if let chunk = slice(formatted, from: start, to: end, startOffset: startOffset, endOffset: endOffset) {
                parts.append(chunk)
            }

            start = end
            startOffset = endOffset
        }

        return parts
    }

    private static func preferredBreak(in text: String, from start: String.Index, to end: String.Index) -> String.Index? {
        let window = text[start ..< end]
        if let blank = window.range(of: "\n\n", options: .backwards), blank.upperBound > start {
            return blank.upperBound
        }
        var cursor = end
        var newlineBreak: String.Index?
        var spaceBreak: String.Index?
        while cursor > start {
            let prev = text.index(before: cursor)
            let char = text[prev]
            if newlineBreak == nil, char.unicodeScalars.allSatisfy({ CharacterSet.newlines.contains($0) }) {
                newlineBreak = cursor
                break
            }
            if spaceBreak == nil, char.unicodeScalars.allSatisfy({ CharacterSet.whitespaces.contains($0) }) {
                spaceBreak = cursor
            }
            cursor = prev
        }
        return newlineBreak ?? spaceBreak
    }

    private static func slice(_ formatted: ClientFormattedText, from start: String.Index, to end: String.Index, startOffset: Int, endOffset: Int) -> ClientFormattedText? {
        let text = formatted.text
        var trimStart = start
        var trimEnd = end
        while trimStart < trimEnd, text[trimStart].unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) {
            trimStart = text.index(after: trimStart)
        }
        while trimEnd > trimStart {
            let prev = text.index(before: trimEnd)
            if text[prev].unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) {
                trimEnd = prev
            } else {
                break
            }
        }
        guard trimStart < trimEnd else { return nil }
        let chunkText = String(text[trimStart ..< trimEnd])
        let lowerUTF16 = startOffset + text.utf16.distance(from: start, to: trimStart)
        let upperUTF16 = endOffset - text.utf16.distance(from: trimEnd, to: end)
        let chunkEntities: [MessageTextEntity] = formatted.entities.compactMap { entity in
            let lo = max(entity.range.lowerBound, lowerUTF16)
            let hi = min(entity.range.upperBound, upperUTF16)
            guard hi > lo else { return nil }
            return MessageTextEntity(range: (lo - lowerUTF16) ..< (hi - lowerUTF16), type: entity.type)
        }
        return ClientFormattedText(text: chunkText, entities: chunkEntities)
    }
}
