enum SentenceBreaks {
    private static let spacedMarks: Set<Character> = [".", "!", "?", "…"]
    private static let marks: Set<Character> = ["。", "！", "？", "؟", "۔", "।", "॥", "։", "።", "፧", "။", "។", "៕", "།"]
    private static let closings: Set<Character> = ["\"", "'", ")", "]", "}", "»", "”", "’", "」", "』", "）"]

    static func sentences(in text: String) -> [String] {
        let characters = Array(text)
        var sentences: [String] = [], start = 0, index = characters.firstIndex { !$0.isWhitespace } ?? characters.count
        guard index < characters.count else { return [] }
        while index < characters.count {
            let mark = index
            index += 1
            let isSpaced = spacedMarks.contains(characters[mark]), isLine = characters[mark].isNewline
            guard isSpaced || isLine || marks.contains(characters[mark]) else { continue }
            while !isLine, index < characters.count, isMark(characters[index]) || closings.contains(characters[index]) { index += 1 }
            let end = index
            while index < characters.count, characters[index].isWhitespace { index += 1 }
            if isSpaced, index < characters.count, !characters[end ..< index].contains(where: \.isNewline) {
                let goesOn = characters[index].isLowercase && ".…".contains(characters[mark])
                if end == index || goesOn || isInitial(before: mark, in: characters) { continue }
            }
            sentences.append(String(characters[start ..< index]))
            start = index
        }
        if start < characters.count { sentences.append(String(characters[start...])) }
        return sentences
    }

    private static func isMark(_ character: Character) -> Bool { spacedMarks.contains(character) || marks.contains(character) }

    private static func isInitial(before mark: Int, in characters: [Character]) -> Bool {
        characters[mark] == "." && mark > 0 && characters[mark - 1].isUppercase && (mark == 1 || !characters[mark - 2].isLetter)
    }
}
