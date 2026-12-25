import Foundation

public extension NSString {
    func wordRanges(in range: NSRange) -> [NSRange] {
        #if canImport(Darwin)
        var words: [NSRange] = []
        enumerateSubstrings(in: range, options: [.byWords, .substringNotRequired]) { _, word, _, _ in words.append(word) }
        return words
        #else
        return WordBoundaries.words(in: self, range)
        #endif
    }

    func searchTokenRanges() -> [NSRange] {
        #if canImport(Darwin)
        let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, self, CFRangeMake(0, length), UInt(kCFStringTokenizerUnitWord), CFLocaleCopyCurrent())
        var tokens: [NSRange] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if token.location >= 0, token.length != 0 { tokens.append(NSRange(location: token.location, length: token.length)) }
        }
        return tokens
        #else
        return wordRanges(in: NSRange(location: 0, length: length)).flatMap { WordBoundaries.parts(of: self, $0) }
        #endif
    }
}

enum WordBoundaries {
    private static let expression = try? NSRegularExpression(pattern: "\\b", options: .useUnicodeWordBoundaries)

    static func words(in text: NSString, _ range: NSRange) -> [NSRange] {
        let part = text.substring(with: range), units = part as NSString
        let places = expression?.matches(in: part, range: NSRange(location: 0, length: units.length)).map(\.range.location) ?? []
        return zip([0] + places, places + [units.length]).compactMap { start, end in
            guard start < end, isWord(units.substring(with: NSRange(location: start, length: end - start))) else { return nil }
            return NSRange(location: range.location + start, length: end - start)
        }
    }

    static func parts(of text: NSString, _ word: NSRange) -> [NSRange] {
        let written = text.substring(with: word)
        guard written.contains(where: \.isLetter) else { return [word] }
        return written.split { $0 == "." || $0 == "_" || $0 == ":" }.map { part in
            NSRange(location: word.location + written.utf16.distance(from: written.startIndex, to: part.startIndex), length: part.utf16.count)
        }
    }

    private static func isWord(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}
