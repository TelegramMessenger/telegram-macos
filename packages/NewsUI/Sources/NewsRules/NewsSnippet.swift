import Foundation

package func newsSnippetStart(in text: String, before match: Int, reach: Int = 12) -> Int {
    var start = 0, offset = 0, inside = false, joined = false
    for scalar in text.unicodeScalars {
        guard offset < match - reach else { break }
        if scalar.standsAsWord {
            (start, inside, joined) = (offset, false, false)
        } else if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
            if !inside, !scalar.properties.generalCategory.isMark { start = offset }
            (inside, joined) = (true, false)
        } else if scalar.value != 0x200D, scalar.value != 0xFE0F {
            (inside, joined) = (inside && !joined && "'’.".unicodeScalars.contains(scalar), true)
        }
        offset += scalar.utf16.count
    }
    return start
}

private extension Unicode.GeneralCategory {
    var isMark: Bool { self == .nonspacingMark || self == .spacingMark || self == .enclosingMark }
}

private extension Unicode.Scalar {
    var standsAsWord: Bool {
        guard !properties.generalCategory.isMark else { return false }
        return properties.isIdeographic || [0x3041...0x309F, 0x0E01...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF].contains { $0.contains(value) }
    }
}
