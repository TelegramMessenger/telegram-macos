import Foundation

struct LanguageModel {
    static let latin = LanguageModel(LanguageWords.latin)
    static let cyrillic = LanguageModel(LanguageWords.cyrillic)
    static let arabic = LanguageModel(LanguageWords.arabic)
    static let devanagari = LanguageModel(LanguageWords.devanagari)

    private struct Pair: Hashable { let first, second: Unicode.Scalar }

    private static let wordEdge: Unicode.Scalar = " "
    private static let plainLetters: [Unicode.Scalar: String] = ["ł": "l", "đ": "d", "ð": "d", "ı": "i", "ø": "o", "æ": "ae", "ß": "ss", "ё": "е"]
    private static let shareOfListedWords = 0.8, shareOfBorrowedWords = 0.03, rankOffset = 6.0
    private static let pairSmoothing = 80.0, letterSmoothing = 0.5
    private static let lettersOfUnknownLanguage = 26.0, trustInEvidence = 0.65

    private let languages: [String]
    private var listed: [String: [(language: Int, probability: Double)]] = [:]
    private var pairs: [Pair: [Double]] = [:]
    private var openings: [Unicode.Scalar: [Double]] = [:]
    private var letters: [Unicode.Scalar: [Double]] = [:]
    private var totals: [Double]

    init(_ lists: [(language: String, words: String)]) {
        languages = lists.map(\.language)
        totals = [Double](repeating: 0, count: lists.count)
        let none = totals
        for (language, list) in lists.enumerated() {
            let words = list.words.split(separator: " ").map(String.init), known = Set(words)
            let ranks = words.indices.map { 1 / (Double($0) + Self.rankOffset) }, sum = ranks.reduce(0, +)
            for (word, rank) in zip(words, ranks) {
                let plain = Self.withoutAccents(word)
                for form in known.contains(plain) ? [word] : [word, plain] {
                    listed[form, default: []].append((language, rank / sum))
                }
                var previous = Self.wordEdge
                for letter in Array(word.unicodeScalars) + [Self.wordEdge] {
                    pairs[Pair(first: previous, second: letter), default: none][language] += 1
                    openings[previous, default: none][language] += 1
                    letters[letter, default: none][language] += 1
                    totals[language] += 1
                    previous = letter
                }
            }
        }
    }

    func lists(_ word: String) -> Bool { listed[word] != nil }

    func probabilities(of words: [String]) -> [String: Double] {
        var scores = [Double](repeating: 0, count: languages.count), unknown = 0.0
        for word in words {
            var likelihoods = spelling(of: word).map { $0 * (1 - Self.shareOfListedWords) }
            for (language, probability) in listed[word] ?? [] { likelihoods[language] += probability * Self.shareOfListedWords }
            let borrowed = likelihoods.reduce(0, +) / Double(languages.count) * Self.shareOfBorrowedWords
            for language in languages.indices { scores[language] += log(likelihoods[language] * (1 - Self.shareOfBorrowedWords) + borrowed) }
            unknown -= log(Self.lettersOfUnknownLanguage) * Double(word.unicodeScalars.count + 1)
        }
        let best = scores.reduce(unknown, max)
        let weights = scores.map { exp(($0 - best) * Self.trustInEvidence) }
        let sum = weights.reduce(exp((unknown - best) * Self.trustInEvidence), +)
        return Dictionary(uniqueKeysWithValues: zip(languages, weights.map { $0 / sum }))
    }

    private func spelling(of word: String) -> [Double] {
        var likelihoods = [Double](repeating: 1, count: languages.count), previous = Self.wordEdge
        for letter in Array(word.unicodeScalars) + [Self.wordEdge] {
            let pair = pairs[Pair(first: previous, second: letter)], opening = openings[previous], single = letters[letter]
            for language in languages.indices {
                let alone = ((single?[language] ?? 0) + Self.letterSmoothing) / (totals[language] + Self.letterSmoothing * Double(letters.count + 1))
                likelihoods[language] *= ((pair?[language] ?? 0) + alone * Self.pairSmoothing) / ((opening?[language] ?? 0) + Self.pairSmoothing)
            }
            previous = letter
        }
        return likelihoods
    }

    private static func withoutAccents(_ word: String) -> String {
        word.unicodeScalars.map { letter in
            if let plain = plainLetters[letter] { return plain }
            guard !letter.isASCII, WritingSystem(letter) == .latin else { return String(letter) }
            return String(String(letter).decomposedStringWithCanonicalMapping.unicodeScalars.prefix(1))
        }.joined()
    }
}
