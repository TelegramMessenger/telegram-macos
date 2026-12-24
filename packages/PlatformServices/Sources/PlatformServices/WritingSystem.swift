enum WritingSystem: Hashable {
    case latin, cyrillic, arabic, devanagari, han, kana, bopomofo
    case single(language: String)

    static let singleLanguages = [
        "am", "bn", "bo", "chr", "el", "gu", "he", "hy", "ka", "km", "kn", "ko", "lo", "ml", "my", "or", "pa", "si", "ta", "te", "th"
    ]

    init?(_ scalar: Unicode.Scalar) {
        switch scalar.value {
        case 0x41 ... 0x5A, 0x61 ... 0x7A, 0xC0 ... 0x2AF, 0x1E00 ... 0x1EFF: self = .latin
        case 0x370 ... 0x3FF, 0x1F00 ... 0x1FFF: self = .single(language: "el")
        case 0x400 ... 0x52F, 0xA640 ... 0xA69F: self = .cyrillic
        case 0x530 ... 0x58F: self = .single(language: "hy")
        case 0x590 ... 0x5FF: self = .single(language: "he")
        case 0x600 ... 0x6FF, 0x750 ... 0x77F, 0x8A0 ... 0x8FF: self = .arabic
        case 0x900 ... 0x97F: self = .devanagari
        case 0x980 ... 0x9FF: self = .single(language: "bn")
        case 0xA00 ... 0xA7F: self = .single(language: "pa")
        case 0xA80 ... 0xAFF: self = .single(language: "gu")
        case 0xB00 ... 0xB7F: self = .single(language: "or")
        case 0xB80 ... 0xBFF: self = .single(language: "ta")
        case 0xC00 ... 0xC7F: self = .single(language: "te")
        case 0xC80 ... 0xCFF: self = .single(language: "kn")
        case 0xD00 ... 0xD7F: self = .single(language: "ml")
        case 0xD80 ... 0xDFF: self = .single(language: "si")
        case 0xE00 ... 0xE7F: self = .single(language: "th")
        case 0xE80 ... 0xEFF: self = .single(language: "lo")
        case 0xF00 ... 0xFFF: self = .single(language: "bo")
        case 0x1000 ... 0x109F: self = .single(language: "my")
        case 0x10A0 ... 0x10FF, 0x1C90 ... 0x1CBF: self = .single(language: "ka")
        case 0x1100 ... 0x11FF, 0x3130 ... 0x318F, 0xAC00 ... 0xD7AF: self = .single(language: "ko")
        case 0x1200 ... 0x139F: self = .single(language: "am")
        case 0x13A0 ... 0x13FF, 0xAB70 ... 0xABBF: self = .single(language: "chr")
        case 0x1780 ... 0x17FF: self = .single(language: "km")
        case 0x3005, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF, 0x20000 ... 0x3FFFF: self = .han
        case 0x3040 ... 0x30FF: self = .kana
        case 0x3100 ... 0x312F: self = .bopomofo
        default: return nil
        }
    }

    var weightOfLetter: Double {
        switch self {
        case .han: return 3
        case .kana, .bopomofo: return 2
        default: return 1
        }
    }

    func languages(of words: [String]) -> [(language: String, value: Double)] {
        switch self {
        case .latin: return LanguageModel.latin.probabilities(of: words)
        case .cyrillic: return LanguageModel.cyrillic.probabilities(of: words)
        case .arabic: return LanguageModel.arabic.probabilities(of: words)
        case .devanagari: return LanguageModel.devanagari.probabilities(of: words)
        case .han: return HanCharacters.probabilities(of: words).map { ($0.key, $0.value) }
        case .kana: return [("ja", 1)]
        case .bopomofo: return [("zh-Hant", 1)]
        case let .single(language): return [(language, words.joined().unicodeScalars.count > 1 ? 1 : 0.6)]
        }
    }
}
