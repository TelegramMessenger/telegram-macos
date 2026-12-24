import Foundation

package struct StoryCaptionMention: Equatable {
    package let query: String
    let usernameRange: NSRange

    package init?(text: String, selection: Range<Int>) {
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

    package func insertion(of username: String, in text: String) -> (range: Range<Int>, text: String, cursor: Int) {
        let range = usernameRange.location ..< NSMaxRange(usernameRange)
        let hasSpace = text.utf16.dropFirst(range.upperBound).first == 0x20
        return (range, hasSpace ? username : username + " ", range.lowerBound + username.utf16.count + 1)
    }

    package static func isWholeUsername(in text: String, range: Range<Int>) -> Bool {
        guard range.count > 1,
              let mention = Self(text: text, selection: range.upperBound..<range.upperBound) else { return false }
        return mention.usernameRange == NSRange((range.lowerBound + 1)..<range.upperBound)
    }

    private static func isQueryCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
