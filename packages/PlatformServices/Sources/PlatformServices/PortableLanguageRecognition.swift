final class PortableLanguageRecognition: PlatformLanguageRecognition {
    static let shared = PortableLanguageRecognition()
    private static let analyzedLength = 512

    let languages = (LanguageWords.languages + WritingSystem.singleLanguages + ["ja", "zh-Hans", "zh-Hant"]).map(PlatformLanguage.init)

    func sentences(in text: String) -> [String] { SentenceBreaks.sentences(in: text) }

    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] {
        let guesses = probabilities(of: WrittenWord.words(in: String(text.prefix(Self.analyzedLength)))).filter { $0.value >= 0.01 }
        let best = guesses.sorted { $0.value == $1.value ? $0.language < $1.language : $0.value > $1.value }.prefix(max(0, maximum))
        return Dictionary(uniqueKeysWithValues: best.map { (PlatformLanguage(rawValue: $0.language), $0.value) })
    }

    func probabilityOfAnotherLanguage(in text: String, than isTarget: (PlatformLanguage) -> Bool) -> Double {
        hypotheses(for: text, maximum: 2).reduce(0) { isTarget($1.key) ? $0 : $0 + $1.value }
    }

    private func probabilities(of words: [WrittenWord]) -> [(language: String, value: Double)] {
        guard let first = words.first?.system else { return [] }
        var groups = words.allSatisfy { $0.system == first } ? [first: words] : Dictionary(grouping: words, by: \.system)
        func letters(_ system: WritingSystem) -> Int { groups[system]?.reduce(0) { $0 + $1.length } ?? 0 }
        let latin = letters(.latin), kana = letters(.kana), han = letters(.han)
        if words.reduce(0, { $0 + $1.length }) - latin > latin / 2 {
            groups[.latin] = groups[.latin]?.filter { LanguageModel.latin.lists($0.text) }
        }
        if kana > 0, han > 0 {
            let isJapanese = kana * 8 >= han, moved = groups.removeValue(forKey: isJapanese ? .han : .kana) ?? []
            groups[isJapanese ? .kana : .han]?.append(contentsOf: moved)
        }
        let parts = groups.map { system, words in
            (languages: system.languages(of: words.map(\.text)), weight: words.reduce(0) { $0 + Double($1.length) * $1.system.weightOfLetter })
        }.filter { $0.weight > 0 }
        let sum = parts.reduce(0) { $0 + $1.weight * $1.weight }
        var probabilities: [(language: String, value: Double)] = []
        probabilities.reserveCapacity(languages.count)
        for part in parts {
            for (language, value) in part.languages {
                let share = value * part.weight * part.weight / sum
                if parts.count > 1, let index = probabilities.firstIndex(where: { $0.language == language }) {
                    probabilities[index].value += share
                } else {
                    probabilities.append((language, share))
                }
            }
        }
        return probabilities
    }
}
