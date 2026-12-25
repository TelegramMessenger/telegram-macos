enum SentenceBreaks {
    private enum Kind { case other, closing, line, mark, spacedMark }

    static func sentences(in text: String) -> [String] {
        let places = Array(text.indices)
        var tokenEnd = 0, isInAddress = false
        var sentences: [String] = [], start = text.startIndex, index = places.firstIndex { !text[$0].isWhitespace } ?? places.count
        guard index < places.count else { return [] }
        while index < places.count {
            let mark = index, kind = kind(at: places[mark], in: text)
            index += 1
            guard kind == .line || kind == .mark || kind == .spacedMark else { continue }
            while kind != .line, index < places.count, [.closing, .mark, .spacedMark].contains(self.kind(at: places[index], in: text)) { index += 1 }
            let end = index
            while index < places.count, text[places[index]].isWhitespace { index += 1 }
            if kind == .spacedMark, index < places.count, !places[end ..< index].contains(where: { text[$0].isNewline }) {
                let goesOn = text[places[index]].isLowercase && ".…".contains(text[places[mark]])
                if end == index {
                    guard mark > 0, "!?".contains(text[places[mark]]),
                          changesScript(text.unicodeScalars[places[mark - 1]], text.unicodeScalars[places[index]]) else { continue }
                    if mark >= tokenEnd {
                        var first = mark
                        while first > 0, !text[places[first - 1]].isWhitespace { first -= 1 }
                        tokenEnd = index
                        while tokenEnd < places.count, !text[places[tokenEnd]].isWhitespace { tokenEnd += 1 }
                        isInAddress = looksLikeAddress(places[first ..< tokenEnd], in: text)
                    }
                    if isInAddress { continue }
                } else if goesOn || isInitial(before: places[mark], in: text) { continue }
            }
            let next = index < places.count ? places[index] : text.endIndex
            sentences.append(String(text[start ..< next]))
            start = next
        }
        if start < text.endIndex { sentences.append(String(text[start...])) }
        return sentences
    }

    private static func changesScript(_ before: Unicode.Scalar, _ after: Unicode.Scalar) -> Bool {
        guard before.properties.isAlphabetic, after.properties.isAlphabetic, let left = WritingSystem(before), let right = WritingSystem(after) else { return false }
        let isChineseOrJapanese = [left, right].contains(.han) && ([left, right].contains(.kana) || [left, right].contains(.bopomofo))
        return left != right && !isChineseOrJapanese
    }

    private static func looksLikeAddress(_ places: ArraySlice<String.Index>, in text: String) -> Bool {
        let scalars = places.map { text.unicodeScalars[$0] }, isPart = scalars.map { $0.properties.isAlphabetic || $0.properties.generalCategory == .decimalNumber }
        return scalars.indices.contains { index in
            "@#:/\\＠＃：／＼".unicodeScalars.contains(scalars[index])
                || ".．。｡".unicodeScalars.contains(scalars[index]) && index > 0 && index + 1 < scalars.count && isPart[index - 1] && isPart[index + 1]
        }
    }

    private static func kind(at place: String.Index, in text: String) -> Kind {
        let scalar = text.unicodeScalars[place], kind: Kind
        switch scalar {
        case ".", "!", "?", "…": kind = .spacedMark
        case "。", "！", "？", "؟", "۔", "।", "॥", "։", "።", "፧", "။", "។", "៕", "།": kind = .mark
        case "\"", "'", ")", "]", "}", "»", "”", "’", "」", "』", "）": kind = .closing
        case "\n" ... "\r", "\u{85}", "\u{2028}", "\u{2029}": return text[place].isNewline ? .line : .other
        default: return .other
        }
        return text[place].unicodeScalars.count == 1 ? kind : .other
    }

    private static func isInitial(before mark: String.Index, in text: String) -> Bool {
        guard text[mark] == ".", mark > text.startIndex else { return false }
        let initial = text.index(before: mark)
        return text[initial].isUppercase && (initial == text.startIndex || !text[text.index(before: initial)].isLetter)
    }
}
