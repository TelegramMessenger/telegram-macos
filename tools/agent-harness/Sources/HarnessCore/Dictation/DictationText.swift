import Foundation

public enum DictationText {
    static let lowercaseOpeners: Set<String> = [
        "a", "an", "and", "as", "because", "but", "for", "if", "nor", "or",
        "so", "the", "then", "though", "to", "when", "while", "yet"
    ]
    static let closing: Set<Character> = [",", ".", "?", "!", ";", ":", ")", "]", "}"]
    static let opening: Set<Character> = ["(", "[", "{"]
    static let spacedAfter: Set<Character> = [".", ",", ";", ":", "!", "?", "…", ")", "]", "}", "”", "’", "»"]

    public static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func join(previous: String, next: String) -> String {
        var joined = setInitialCase(next, uppercase: endsSentence(previous))
        let needsSpace = previous.last.map { !$0.isWhitespace && !opening.contains($0) } == true
            && joined.first.map { !$0.isWhitespace && !closing.contains($0) } == true
        if needsSpace {
            joined.insert(" ", at: joined.startIndex)
        }
        return joined
    }

    public static func needsLeadingSpace(previous: Character, text: String) -> Bool {
        guard let first = text.first else {
            return false
        }
        if first.isWhitespace || closing.contains(first) {
            return false
        }
        return previous.isLetter || previous.isNumber || spacedAfter.contains(previous)
    }

    public static func endsSentence(_ text: String) -> Bool {
        var trimmed = Substring(text)
        while let last = trimmed.last, last.isWhitespace {
            trimmed.removeLast()
        }
        while let last = trimmed.last, ["'", "\"", ")", "]", "}"].contains(last) {
            trimmed.removeLast()
        }
        guard let last = trimmed.last else {
            return false
        }
        return last == "." || last == "?" || last == "!"
    }

    public static func setInitialCase(_ text: String, uppercase: Bool) -> String {
        guard let index = text.firstIndex(where: \.isLetter) else {
            return text
        }
        let character = text[index]
        if uppercase && character.isLowercase {
            return text.replacingCharacters(in: index...index, with: character.uppercased())
        }
        if !uppercase && character.isUppercase && startsWithOpener(text[index...]) {
            return text.replacingCharacters(in: index...index, with: character.lowercased())
        }
        return text
    }

    static func startsWithOpener(_ text: Substring) -> Bool {
        let word = text.prefix { $0.isLetter || $0 == "'" }
        return lowercaseOpeners.contains(word.lowercased())
    }
}
