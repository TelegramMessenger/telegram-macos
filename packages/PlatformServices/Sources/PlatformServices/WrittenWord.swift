import Foundation

struct WrittenWord {
    private static let addresses = #"(?:[a-z][a-z0-9+.-]*://|(?<!\w)www\.)[!-~]+|[!-~]*@[!-~]+|(?<![!-~])[#/$][a-z0-9_]+(?!\w)|(?<!\w)(?:[a-z0-9-]+\.)+[a-z]{2,}(?!\w)(?:[/?][!-~]*)?"#

    let system: WritingSystem
    let text: String
    let length: Int

    static func words(in text: String) -> [WrittenWord] {
        let text = text.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of: addresses, with: " ", options: .regularExpression)
        var words: [WrittenWord] = [], letters: [Unicode.Scalar] = [], current: WritingSystem?, repeats = 0, hasDigits = false
        func finish() {
            if let system = current, system != .latin || !hasDigits {
                words.append(WrittenWord(system: system, text: String(String.UnicodeScalarView(letters)), length: letters.count))
            }
            (letters, current, hasDigits) = ([], nil, false)
        }
        for scalar in text.unicodeScalars where !isInvisible(scalar) {
            let category = scalar.properties.generalCategory
            if category == .decimalNumber {
                if current != .latin { finish() }
                hasDigits = true
            } else if let system = WritingSystem(scalar), isLetter(category) {
                if let current = current, current != system { finish() }
                current = system
                repeats = letters.last == scalar ? repeats + 1 : 1
                if repeats < 3 { letters.append(scalar) } else if repeats == 3 { letters.removeLast() }
            } else {
                finish()
            }
        }
        finish()
        return words
    }

    private static func isLetter(_ category: Unicode.GeneralCategory) -> Bool {
        switch category {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: return true
        default: return false
        }
    }

    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAD, 0x300 ... 0x36F, 0x640, 0x64B ... 0x65F, 0x670, 0x200B, 0x200D, 0xFE00 ... 0xFE0F: return true
        default: return false
        }
    }
}
