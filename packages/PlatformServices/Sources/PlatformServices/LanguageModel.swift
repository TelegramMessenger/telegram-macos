import Foundation

struct LanguageModel {
    static let latin = LanguageModel(LanguageWords.latin)
    static let cyrillic = LanguageModel(LanguageWords.cyrillic)
    static let arabic = LanguageModel(LanguageWords.arabic)
    static let devanagari = LanguageModel(LanguageWords.devanagari)

    private struct Listing {
        let language: Int
        let probability: Double
        var next: Int?
    }

    private struct Chain {
        let first: Int
        var last: Int

        mutating func append(_ entry: Int) -> Int {
            defer { last = entry }
            return last
        }
    }

    private static let wordEdge: Unicode.Scalar = " "
    private static let plainLetters: [Unicode.Scalar: String] = ["ł": "l", "đ": "d", "ð": "d", "ı": "i", "ø": "o", "æ": "ae", "ß": "ss", "ё": "е"]
    private static let shareOfListedWords = 0.8, shareOfBorrowedWords = 0.03, rankOffset = 6.0
    private static let pairSmoothing = 80.0, letterSmoothing = 0.5
    private static let lettersOfUnknownLanguage = 26.0, trustInEvidence = 0.65

    private let languages: [String]
    private var chains: [String: Chain] = [:]
    private var listings: [Listing] = []
    private var letterNumbers: [Int] = []
    private var letterCount = 0
    private var pairRows: [Int] = []
    private var pairs: [Double] = []
    private var openings: [Double] = []
    private var letters: [Double] = []

    init(_ lists: [(language: String, words: String)]) {
        languages = lists.map(\.language)
        chains.reserveCapacity(lists.reduce(0) { $0 + $1.words.utf8.count } / 5)
        let edge = number(adding: Self.wordEdge)
        var plainForms: [Unicode.Scalar: String] = [:], texts: [[Int]] = []
        for (language, list) in lists.enumerated() {
            let words = list.words.utf8.split(separator: UInt8(ascii: " ")).map { String(Substring($0)) }
            let ranks = words.indices.map { 1 / (Double($0) + Self.rankOffset) }, sum = ranks.reduce(0, +)
            let written = listings.count ..< listings.count + words.count
            var text = [edge]
            for (word, rank) in zip(words, ranks) {
                add(word, language: language, probability: rank / sum)
                for letter in word.unicodeScalars { text.append(number(adding: letter)) }
                text.append(edge)
            }
            for (word, rank) in zip(words, ranks) where !word.utf8.allSatisfy({ $0 < 0x80 }) {
                var plain = ""
                for letter in word.unicodeScalars {
                    let form = plainForms[letter] ?? Self.withoutAccent(letter)
                    plainForms[letter] = form
                    plain += form
                }
                if !(chains[plain].map { written.contains($0.last) } ?? false) { add(plain, language: language, probability: rank / sum) }
            }
            texts.append(text)
        }
        measure(texts)
    }

    func lists(_ word: String) -> Bool { chains[word] != nil }

    func probabilities(of words: [String]) -> [(language: String, value: Double)] {
        var scores = [Double](repeating: 0, count: languages.count), likelihoods = scores, unknown = 0.0
        for word in words {
            let length = spell(word, &likelihoods)
            for language in languages.indices { likelihoods[language] *= 1 - Self.shareOfListedWords }
            var next = chains[word]?.first
            while let listing = next.map({ listings[$0] }) {
                likelihoods[listing.language] += listing.probability * Self.shareOfListedWords
                next = listing.next
            }
            let borrowed = likelihoods.reduce(0, +) / Double(languages.count) * Self.shareOfBorrowedWords
            for language in languages.indices { scores[language] += log(likelihoods[language] * (1 - Self.shareOfBorrowedWords) + borrowed) }
            unknown -= log(Self.lettersOfUnknownLanguage) * Double(length + 1)
        }
        let best = scores.reduce(unknown, max)
        let weights = scores.map { exp(($0 - best) * Self.trustInEvidence) }
        let sum = weights.reduce(exp((unknown - best) * Self.trustInEvidence), +)
        return zip(languages, weights).map { ($0, $1 / sum) }
    }

    private func spell(_ word: String, _ likelihoods: inout [Double]) -> Int {
        for language in likelihoods.indices { likelihoods[language] = 1 }
        var previous = 0, length = 0
        for letter in word.unicodeScalars {
            let next = number(of: letter)
            follow(previous, next, &likelihoods)
            (previous, length) = (next, length + 1)
        }
        follow(previous, 0, &likelihoods)
        return length
    }

    private func follow(_ first: Int, _ second: Int, _ likelihoods: inout [Double]) {
        let row = pairRows[first * (letterCount + 1) + second]
        if row >= 0 {
            for language in likelihoods.indices { likelihoods[language] *= pairs[row + language] }
        } else {
            let opening = first * likelihoods.count, letter = second * likelihoods.count
            for language in likelihoods.indices { likelihoods[language] *= letters[letter + language] / openings[opening + language] }
        }
    }

    private mutating func add(_ word: String, language: Int, probability: Double) {
        let entry = listings.count, earlier = chains[word, default: Chain(first: entry, last: entry)].append(entry)
        if earlier != entry { listings[earlier].next = entry }
        listings.append(Listing(language: language, probability: probability, next: nil))
    }

    private mutating func number(adding letter: Unicode.Scalar) -> Int {
        let value = Int(letter.value)
        if value >= letterNumbers.count { letterNumbers += [Int](repeating: -1, count: value + 1 - letterNumbers.count) }
        if letterNumbers[value] < 0 { (letterNumbers[value], letterCount) = (letterCount, letterCount + 1) }
        return letterNumbers[value]
    }

    private func number(of letter: Unicode.Scalar) -> Int {
        let value = Int(letter.value)
        return value < letterNumbers.count && letterNumbers[value] >= 0 ? letterNumbers[value] : letterCount
    }

    private mutating func measure(_ texts: [[Int]]) {
        let count = languages.count, size = letterCount + 1
        var totals = [Double](repeating: 0, count: count)
        pairRows = [Int](repeating: -1, count: size * size)
        openings = [Double](repeating: 0, count: size * count)
        letters = openings
        for (language, text) in texts.enumerated() {
            for (first, second) in zip(text, text.dropFirst()) {
                let pair = first * size + second
                if pairRows[pair] < 0 {
                    pairRows[pair] = pairs.count
                    pairs += repeatElement(0, count: count)
                }
                pairs[pairRows[pair] + language] += 1
                openings[first * count + language] += 1
                letters[second * count + language] += 1
            }
            totals[language] = Double(text.count - 1)
        }
        for index in letters.indices {
            let alone = (letters[index] + Self.letterSmoothing) / (totals[index % count] + Self.letterSmoothing * Double(letterCount + 1))
            letters[index] = alone * Self.pairSmoothing
            openings[index] += Self.pairSmoothing
        }
        for (pair, row) in pairRows.enumerated() where row >= 0 {
            for language in 0 ..< count {
                pairs[row + language] = (pairs[row + language] + letters[pair % size * count + language]) / openings[pair / size * count + language]
            }
        }
    }

    private static func withoutAccent(_ letter: Unicode.Scalar) -> String {
        if let plain = plainLetters[letter] { return plain }
        guard !letter.isASCII, WritingSystem(letter) == .latin else { return String(letter) }
        return String(String(letter).decomposedStringWithCanonicalMapping.unicodeScalars.prefix(1))
    }
}
