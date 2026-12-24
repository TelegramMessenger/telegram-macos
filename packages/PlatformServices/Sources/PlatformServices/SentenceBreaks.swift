enum SentenceBreaks {
    private enum Kind { case other, closing, line, mark, spacedMark }

    static func sentences(in text: String) -> [String] {
        let places = Array(text.indices)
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
                if end == index || goesOn || isInitial(before: places[mark], in: text) { continue }
            }
            let next = index < places.count ? places[index] : text.endIndex
            sentences.append(String(text[start ..< next]))
            start = next
        }
        if start < text.endIndex { sentences.append(String(text[start...])) }
        return sentences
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
