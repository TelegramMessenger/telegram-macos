import Foundation
import Postbox
import TelegramCore

struct ClientFormattedText: Equatable {
    let text: String
    let entities: [MessageTextEntity]
}

enum ClientFormatting {
    static let maxMessageLength = 4096
    static let markdownParsingLimit = 65536

    private static let codeLanguageCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+-#.")

    static func parse(_ raw: String, existing: [MessageTextEntity] = []) -> ClientFormattedText {
        guard !raw.isEmpty else { return ClientFormattedText(text: "", entities: []) }
        let source = raw as NSString
        guard source.length <= markdownParsingLimit, ComposerMarkdownScanner.mayContainMarkup(raw) else {
            return ClientFormattedText(text: raw, entities: existing)
        }

        let scanner = ComposerMarkdownScanner(source)
        let sortedExisting = existing.sorted {
            $0.range.lowerBound == $1.range.lowerBound ? $0.range.upperBound < $1.range.upperBound : $0.range.lowerBound < $1.range.lowerBound
        }
        var firstCandidate = 0
        var enclosedIndices: Set<Int> = []
        var removals: [(range: NSRange, removed: Int)] = []
        var parsed: [MessageTextEntity] = []
        var parts: [String] = []
        var rawOffset = 0
        var cursor = 0

        while let match = scanner.firstMatch(anchorStart: cursor, from: cursor) {
            var skipMatch = false
            while firstCandidate < sortedExisting.count, sortedExisting[firstCandidate].range.upperBound <= match.delimitedRange.location {
                firstCandidate += 1
            }
            if firstCandidate < sortedExisting.count {
                var enclosed: Set<Int> = []
                for index in firstCandidate ..< sortedExisting.count {
                    let entity = sortedExisting[index]
                    let entityRange = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                    if entityRange.location >= NSMaxRange(match.delimitedRange) { break }
                    if NSIntersectionRange(entityRange, match.delimitedRange).length > 0 {
                        let body = match.range(at: 3)
                        let closing = match.range(at: 4)
                        let inlineCode = match.range(at: 8)
                        let isQuote: Bool
                        let isPre: Bool
                        switch entity.type {
                        case .BlockQuote: (isQuote, isPre) = (true, false)
                        case .Pre: (isQuote, isPre) = (false, true)
                        default: (isQuote, isPre) = (false, false)
                        }
                        if !isQuote, body.location != NSNotFound, entityRange.location >= body.location, NSMaxRange(entityRange) <= NSMaxRange(isPre ? closing : body) {
                            enclosed.insert(index)
                        } else if !isQuote, !isPre, inlineCode.location != NSNotFound, source.substring(with: match.range(at: 7)) == "`", entityRange.location >= inlineCode.location, NSMaxRange(entityRange) <= NSMaxRange(inlineCode) {
                            enclosed.insert(index)
                        } else if isQuote, entityRange.location <= match.delimitedRange.location, NSMaxRange(entityRange) >= NSMaxRange(match.delimitedRange) {
                            continue
                        } else {
                            skipMatch = true
                            break
                        }
                    }
                }
                if !skipMatch { enclosedIndices.formUnion(enclosed) }
            }

            let relativeLocation = match.range.location - cursor
            let matchIndex = rawOffset + relativeLocation
            parts.append(source.substring(with: NSRange(location: cursor, length: relativeLocation)))

            let fenceBody = match.range(at: 3)
            if fenceBody.location != NSNotFound {
                if !skipMatch {
                    var body = source.substring(with: fenceBody)
                    var language = ""
                    let bodyNS = body as NSString
                    let newline = bodyNS.range(of: "\n")
                    if newline.location != 0, newline.location != NSNotFound {
                        let lang = bodyNS.substring(with: NSRange(location: 0, length: newline.location))
                        let code = bodyNS.substring(from: newline.location)
                        if lang.rangeOfCharacter(from: codeLanguageCharacters.inverted) == nil, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            language = lang
                            body = bodyNS.substring(with: NSRange(location: newline.location, length: bodyNS.length - newline.location))
                            rawOffset -= newline.location
                        }
                    }
                    let trimmedNS = body as NSString
                    if trimmedNS.length > 1, trimmedNS.substring(to: 1) == "\n" {
                        body = trimmedNS.substring(from: 1)
                        rawOffset -= 1
                    }
                    let bodyLen = (body as NSString).length
                    rawOffset -= match.range(at: 2).length + match.range(at: 4).length
                    let lead = match.range(at: 1)
                    parts.append(source.substring(with: lead) + body + source.substring(with: match.range(at: 5)))
                    parsed.append(MessageTextEntity(range: matchIndex + lead.length ..< matchIndex + lead.length + bodyLen, type: .Pre(language: language.isEmpty ? nil : language)))
                    if !sortedExisting.isEmpty {
                        removals.append((match.delimitedRange, match.delimitedRange.length - bodyLen))
                    }
                } else {
                    let body = source.substring(with: fenceBody)
                    let delim = source.substring(with: match.range(at: 2))
                    parts.append(source.substring(with: match.range(at: 1)) + delim + body + delim + source.substring(with: match.range(at: 5)))
                }
            }

            let inlineBody = match.range(at: 8)
            if inlineBody.location != NSNotFound {
                let body = source.substring(with: inlineBody)
                let delim = source.substring(with: match.range(at: 7))
                if !skipMatch {
                    let lead = match.range(at: 6)
                    parts.append(source.substring(with: lead) + body + source.substring(with: match.range(at: 9)))
                    let range = matchIndex + lead.length ..< matchIndex + lead.length + inlineBody.length
                    switch delim {
                    case "`": parsed.append(MessageTextEntity(range: range, type: .Code))
                    case "**": parsed.append(MessageTextEntity(range: range, type: .Bold))
                    case "~~": parsed.append(MessageTextEntity(range: range, type: .Strikethrough))
                    case "__": parsed.append(MessageTextEntity(range: range, type: .Italic))
                    case "||": parsed.append(MessageTextEntity(range: range, type: .Spoiler))
                    default: break
                    }
                    let delimLen = match.range(at: 7).length * 2
                    if !sortedExisting.isEmpty {
                        removals.append((match.delimitedRange, delimLen))
                    }
                    rawOffset -= delimLen
                } else {
                    parts.append(source.substring(with: match.range(at: 6)) + delim + body + delim + source.substring(with: match.range(at: 9)))
                }
            }

            rawOffset += match.range.length + relativeLocation
            cursor = NSMaxRange(match.range)
        }

        if parts.isEmpty {
            return ClientFormattedText(text: raw, entities: existing)
        }

        if cursor < source.length {
            parts.append(source.substring(from: cursor))
        }
        let resultText = parts.joined()
        let resultLength = (resultText as NSString).length

        var shiftedExisting: [MessageTextEntity] = []
        if !sortedExisting.isEmpty {
            shiftedExisting.reserveCapacity(sortedExisting.count)
            for (index, entity) in sortedExisting.enumerated() where !enclosedIndices.contains(index) {
                var lower = entity.range.lowerBound
                var upper = entity.range.upperBound
                for removal in removals {
                    let remEnd = NSMaxRange(removal.range)
                    if remEnd <= entity.range.lowerBound {
                        lower -= removal.removed
                        upper -= removal.removed
                    } else if removal.range.location >= entity.range.lowerBound, remEnd <= entity.range.upperBound {
                        upper -= removal.removed
                    }
                }
                lower = max(0, min(lower, resultLength))
                upper = max(lower, min(upper, resultLength))
                if upper > lower {
                    shiftedExisting.append(MessageTextEntity(range: lower ..< upper, type: entity.type))
                }
            }
        }

        let all = (shiftedExisting + parsed).sorted {
            $0.range.lowerBound == $1.range.lowerBound ? $0.range.upperBound < $1.range.upperBound : $0.range.lowerBound < $1.range.lowerBound
        }
        return ClientFormattedText(text: resultText, entities: all)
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
