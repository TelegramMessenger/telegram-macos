import Foundation
import NaturalLanguage
import PlatformServices

public extension MacPlatform {
    var languageRecognition: PlatformLanguageRecognition { MacLanguageRecognition.shared }
}

final class MacLanguageRecognition: PlatformLanguageRecognition {
    static let shared = MacLanguageRecognition()
    private static let lock = NSLock()
    @available(macOS 10.14, *)
    private static let recognizer = NLLanguageRecognizer()

    var languages: [PlatformLanguage] {
        guard #available(macOS 10.14, *) else { return [] }
        var languages: [NLLanguage] = [
            .amharic, .arabic, .armenian, .bengali, .bulgarian, .burmese,
            .catalan, .cherokee, .croatian, .czech, .danish, .dutch,
            .english, .finnish, .french, .georgian, .german, .greek,
            .gujarati, .hebrew, .hindi, .hungarian, .icelandic, .indonesian,
            .italian, .japanese, .kannada, .khmer, .korean, .lao,
            .malay, .malayalam, .marathi, .mongolian, .norwegian, .oriya,
            .persian, .polish, .portuguese, .punjabi, .romanian, .russian,
            .simplifiedChinese, .sinhalese, .slovak, .spanish, .swedish,
            .tamil, .telugu, .thai, .tibetan, .traditionalChinese, .turkish,
            .ukrainian, .urdu, .vietnamese
        ]
        if #available(macOS 13.0, *) { languages.append(.kazakh) }
        return languages.map { PlatformLanguage(rawValue: $0.rawValue) }
    }

    func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex ..< text.endIndex, options: .bySentences) { sentence, _, _, _ in
            if let sentence { sentences.append(sentence) }
        }
        return sentences
    }

    func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] {
        guard #available(macOS 10.14, *) else { return [:] }
        return Self.lock.withLock {
            Self.recognizer.processString(text)
            defer { Self.recognizer.reset() }
            let found = Self.recognizer.languageHypotheses(withMaximum: maximum)
            return Dictionary(uniqueKeysWithValues: found.map { (PlatformLanguage(rawValue: $0.key.rawValue), $0.value) })
        }
    }
}
