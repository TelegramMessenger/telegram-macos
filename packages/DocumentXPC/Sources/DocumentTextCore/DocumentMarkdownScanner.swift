import Foundation

public enum DocumentMarkdownScanner {
    static func hasFormula<Units: RandomAccessCollection>(_ units: Units) -> Bool where Units.Element == UInt16, Units.Index == Int {
        DocumentInlineMarkdownParser.check(String(decoding: units, as: UTF16.self), mode: 2)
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

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit < 128 ? unit == 32 || (9 ... 13).contains(unit) : Unicode.Scalar(unit)?.properties.isWhitespace == true
    }
}
