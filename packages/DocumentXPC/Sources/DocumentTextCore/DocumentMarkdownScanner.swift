import Foundation

public enum DocumentMarkdownScanner {
    static func hasFormula<Units: RandomAccessCollection>(_ units: Units) -> Bool where Units.Element == UInt16, Units.Index == Int {
        var paren: Int?
        var isOpen = false
        var isMarked = false
        var previous: UInt16 = 0
        for index in units.indices {
            let unit = units[index]
            let next = index + 1 < units.endIndex ? units[index + 1] : nil
            switch unit {
            case 10 ... 13, 0x85, 0x2028, 0x2029:
                paren = nil
            case 92:
                if next == 41, let paren, index > paren + 2 { return true }
                if next == 40, paren == nil, previous != 92 { paren = index }
                if next.map(isLetter) == true { isMarked = true }
            case 94, 95, 123, 125:
                isMarked = true
            case 36:
                if isOpen, isMarked, !isSpace(previous), next != 36 { return true }
                isOpen = previous != 92 && previous != 36 && next.map(isSpace) == false
                isMarked = false
            default:
                break
            }
            previous = unit
        }
        return false
    }

    static func unclosedLinks<Units: RandomAccessCollection>(_ units: Units) -> [Int] where Units.Element == UInt16, Units.Index == Int {
        var unclosed: [Int] = []
        var index = units.endIndex
        var next: UInt16 = 0
        var written: UInt16 = 0
        var isTitle = false
        var closesAfterQuote = false
        var opens: Int?
        while index > units.startIndex {
            index -= 1
            let unit = units[index]
            if unit > 62, unit < 128 {
                (next, written) = (unit, unit)
                continue
            }
            let closesAfterSpace = written == 41 || written == 34 && isTitle
            if isSpace(unit) {
                opens = closesAfterSpace ? .min : nil
                next = unit
                continue
            }
            let previous = index > units.startIndex ? units[index - 1] : 0
            switch unit {
            case 34:
                (isTitle, closesAfterQuote) = (closesAfterQuote, written == 41)
            case 40:
                if previous == 93, !isSpace(next), opens.map({ $0 > 2 }) != false { unclosed.append(index) }
                if previous != 92, let count = opens { opens = count + 1 }
            case 41:
                opens = .min
            case 62:
                let closes = next == 41 || isSpace(next) && closesAfterSpace
                opens = closes ? .min : previous == 92 && opens != nil ? 0 : nil
            default:
                break
            }
            (next, written) = (unit, unit)
        }
        return unclosed
    }

    private static func isLetter(_ unit: UInt16) -> Bool {
        (65 ... 90).contains(unit & ~32)
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit < 128 ? unit == 32 || (9 ... 13).contains(unit) : Unicode.Scalar(unit)?.properties.isWhitespace == true
    }
}
