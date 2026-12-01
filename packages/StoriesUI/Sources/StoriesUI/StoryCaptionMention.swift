import Foundation

struct StoryCaptionMention: Equatable {
    let query: String
    let usernameRange: NSRange

    init?(text: String, selection: Range<Int>) {
        let utf16 = text.utf16
        guard selection.isEmpty, selection.lowerBound > 0, selection.lowerBound <= utf16.count else { return nil }
        let utf16Cursor = utf16.index(utf16.startIndex, offsetBy: selection.lowerBound)
        guard let cursor = utf16Cursor.samePosition(in: text) else { return nil }

        var start = cursor
        while start > text.startIndex, Self.isQueryCharacter(text[text.index(before: start)]) {
            text.formIndex(before: &start)
        }
        guard start > text.startIndex else { return nil }
        let at = text.index(before: start)
        guard text[at] == "@" else { return nil }
        if at > text.startIndex {
            let previous = text[text.index(before: at)]
            guard previous.isWhitespace || previous == "." || previous == "," else { return nil }
        }

        var end = cursor
        while end < text.endIndex, Self.isQueryCharacter(text[end]) {
            text.formIndex(after: &end)
        }
        self.query = String(text[start..<cursor])
        self.usernameRange = NSRange(start..<end, in: text)
    }

    func replacingUsername(with username: String, in text: NSAttributedString) -> (text: NSAttributedString, selection: Range<Int>) {
        let updated = NSMutableAttributedString(attributedString: text)
        let original = text.string as NSString
        let end = NSMaxRange(usernameRange)
        let hasSpace = end < original.length && original.character(at: end) == 0x20
        updated.replaceCharacters(in: usernameRange, with: hasSpace ? username : username + " ")
        let cursor = usernameRange.location + username.utf16.count + 1
        return (updated, cursor..<cursor)
    }

    static func isWholeUsername(in text: String, range: Range<Int>) -> Bool {
        guard range.count > 1,
              let mention = Self(text: text, selection: range.upperBound..<range.upperBound) else { return false }
        return mention.usernameRange == NSRange((range.lowerBound + 1)..<range.upperBound)
    }

    private static func isQueryCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
