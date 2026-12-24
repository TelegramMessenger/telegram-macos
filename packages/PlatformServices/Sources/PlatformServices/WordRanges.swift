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

    private static func isWord(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}
