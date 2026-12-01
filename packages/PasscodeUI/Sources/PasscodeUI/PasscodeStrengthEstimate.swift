import Foundation
import Localization

enum PasscodeStrength: Int, Equatable {
    case empty
    case weak
    case normal
    case strong

    init(passcode: String) {
        if passcode.isEmpty {
            self = .empty
            return
        }
        let bits = PasscodeStrengthEstimator.bits(passcode)
        if bits < 28 {
            self = .weak
        } else if bits < 50 {
            self = .normal
        } else {
            self = .strong
        }
    }

    var filledSegments: Int {
        return rawValue
    }

    var title: String {
        switch self {
        case .empty:
            return ""
        case .weak:
            return strings().passcodeStrengthEstimateWeak
        case .normal:
            return strings().passcodeStrengthEstimateNormal
        case .strong:
            return strings().passcodeStrengthEstimateStrong
        }
    }
}

enum PasscodeStrengthEstimator {
    private struct Token {
        let length: Int
        let bits: Double

        func isBetter(than other: Token?) -> Bool {
            guard let other else {
                return true
            }
            return length > other.length || (length == other.length && bits < other.bits)
        }
    }

    private static let commonWords: [[Character]] = [
        "password", "passcode", "passwort", "qwerty", "qwertz", "azerty", "letmein", "welcome", "monkey", "dragon",
        "master", "sunshine", "princess", "football", "baseball", "soccer", "hockey", "iloveyou", "admin", "login",
        "hello", "shadow", "superman", "batman", "trustno1", "freedom", "whatever", "secret", "summer", "winter",
        "spring", "autumn", "love", "telegram", "google", "apple", "starwars", "pokemon", "killer", "hunter",
        "access", "flower", "computer", "internet", "samsung", "iphone", "pass", "test", "guest", "user",
        "root", "changeme", "default", "family", "friend", "angel", "charlie", "michael", "jordan", "thomas",
        "daniel", "jessica", "ashley", "ranger", "buster", "cookie", "cheese", "banana", "orange", "purple",
        "chocolate", "january", "february", "march", "april", "june", "july", "august", "september", "october",
        "november", "december", "monday", "friday", "sunday", "пароль", "привет", "любовь", "солнышко", "котик"
    ].map(Array.init)

    private static let sequenceLines: [[Character: Int]] = [
        "abcdefghijklmnopqrstuvwxyz", "0123456789", "qwertyuiop", "asdfghjkl", "zxcvbnm",
        "1qaz", "2wsx", "3edc", "4rfv", "5tgb", "6yhn", "7ujm", "8ik", "9ol", "0p",
        "абвгдеёжзийклмнопрстуфхцчшщъыьэюя", "йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю"
    ].map { line in
        var indexes: [Character: Int] = [:]
        for (index, character) in line.enumerated() {
            indexes[character] = index
        }
        return indexes
    }

    private static let substitutions: [Character: [Character]] = [
        "@": ["a"], "4": ["a"], "8": ["b"], "3": ["e"], "1": ["i", "l"], "!": ["i", "l"], "|": ["i", "l"],
        "0": ["o"], "$": ["s"], "5": ["s"], "7": ["t"], "+": ["t"]
    ]

    static func bits(_ passcode: String) -> Double {
        let characters = Array(passcode)
        let lowered = characters.map(lowercased)
        var total: Double = 0
        var index = 0
        while index < characters.count {
            if let token = bestToken(at: index, characters: characters, lowered: lowered), token.bits < plainBits(characters[index ..< index + token.length]) {
                total += token.bits
                index += token.length
            } else {
                total += characterBits(characters[index])
                index += 1
            }
        }
        return total
    }

    private static func bestToken(at index: Int, characters: [Character], lowered: [Character]) -> Token? {
        let candidates = [
            repeatToken(at: index, characters: characters),
            sequenceToken(at: index, characters: characters, lowered: lowered),
            wordToken(at: index, characters: characters, lowered: lowered),
            yearToken(at: index, characters: characters),
            referenceToken(at: index, characters: characters)
        ]
        var best: Token?
        for case let candidate? in candidates where candidate.isBetter(than: best) {
            best = candidate
        }
        return best
    }

    private static func repeatToken(at index: Int, characters: [Character]) -> Token? {
        var length = 1
        while index + length < characters.count, characters[index + length] == characters[index] {
            length += 1
        }
        guard length >= 3 else {
            return nil
        }
        return Token(length: length, bits: characterBits(characters[index]) + log2(Double(length)))
    }

    private static func sequenceToken(at index: Int, characters: [Character], lowered: [Character]) -> Token? {
        guard index + 2 < lowered.count else {
            return nil
        }
        var best: Token?
        for line in sequenceLines {
            guard let first = line[lowered[index]], let second = line[lowered[index + 1]] else {
                continue
            }
            let step = second - first
            guard step == 1 || step == -1 else {
                continue
            }
            var length = 2
            var previous = second
            while index + length < lowered.count, let next = line[lowered[index + length]], next - previous == step {
                previous = next
                length += 1
            }
            guard length >= 3 else {
                continue
            }
            let shifted: Double = characters[index ..< index + length].contains(where: { $0.isUppercase }) ? 1 : 0
            let reversed: Double = step < 0 ? 1 : 0
            let token = Token(length: length, bits: log2(Double(line.count)) + log2(Double(length)) + reversed + shifted)
            if token.isBetter(than: best) {
                best = token
            }
        }
        return best
    }

    private static func wordToken(at index: Int, characters: [Character], lowered: [Character]) -> Token? {
        var best: Token?
        for word in commonWords where index + word.count <= characters.count && word.count > (best?.length ?? 0) {
            var substituted = 0
            var matches = true
            for offset in 0 ..< word.count {
                let position = index + offset
                if lowered[position] == word[offset] {
                    continue
                }
                if substitutions[characters[position]]?.contains(word[offset]) == true {
                    substituted += 1
                    continue
                }
                matches = false
                break
            }
            if matches {
                let shifted: Double = characters[index ..< index + word.count].contains(where: { $0.isUppercase }) ? 1 : 0
                best = Token(length: word.count, bits: log2(Double(commonWords.count)) + shifted + Double(substituted))
            }
        }
        return best
    }

    private static func yearToken(at index: Int, characters: [Character]) -> Token? {
        guard index + 4 <= characters.count else {
            return nil
        }
        let slice = characters[index ..< index + 4]
        guard slice.allSatisfy({ $0.isASCII && $0.isNumber }), let year = Int(String(slice)), (1900 ... 2099).contains(year) else {
            return nil
        }
        return Token(length: 4, bits: log2(200))
    }

    private static func referenceToken(at index: Int, characters: [Character]) -> Token? {
        var bestLength = 0
        for start in 0 ..< index {
            var length = 0
            while index + length < characters.count, characters[start + length] == characters[index + length] {
                length += 1
            }
            bestLength = max(bestLength, length)
        }
        guard bestLength >= 3 else {
            return nil
        }
        return Token(length: bestLength, bits: max(2, log2(Double(index)) + log2(Double(bestLength))))
    }

    private static func plainBits(_ characters: ArraySlice<Character>) -> Double {
        return characters.reduce(0) { $0 + characterBits($1) }
    }

    private static func characterBits(_ character: Character) -> Double {
        if character.isASCII {
            if character.isLowercase {
                return log2(26)
            }
            if character.isUppercase {
                return log2(26) + 1
            }
            if character.isNumber {
                return log2(10)
            }
            return log2(33)
        }
        if character.isLetter {
            return log2(33) + (character.isUppercase ? 1 : 0)
        }
        return 6
    }

    private static func lowercased(_ character: Character) -> Character {
        let lowered = String(character).lowercased()
        return lowered.count == 1 ? (lowered.first ?? character) : character
    }
}
