import Foundation

struct DialledText {
    let digits: String
    let extensionDigits: String?

    init?(_ text: String) {
        guard text.utf16.count <= 250 else { return nil }
        let candidate = Self.candidate(text.replacingOccurrences(of: "\u{A0}", with: " ", options: .literal))
        guard Self.viable.matches(candidate) else { return nil }
        let (number, extensionDigits) = Self.splitExtension(candidate)
        self.digits = Self.normalized(number)
        self.extensionDigits = extensionDigits
    }

    private static let digit = #"0-9\uFF10-\uFF19\u0660-\u0669\u06F0-\u06F9"#
    private static let separator = #"-x\u2010-\u2015\u2212\u30FC\uFF0D-\uFF0F \u00AD\u200B\u2060\u3000()\uFF08\uFF09\uFF3B\uFF3D.\[\]/~\u2053\u223C\uFF5E*"#
    private static let meaningful = expression("(?s)^.*[\(digit)A-Za-z#]")
    private static let secondNumber = expression(#"[\\/] *x"#)
    private static let viable = expression("^[+\\uFF0B]++(?:[\(separator)]*+[\(digit)]){3}[\(separator)A-Za-z\(digit)]*(?:\(extensionPattern(marks: "x")))?\\z")
    private static let trailingExtension = expression("(?:\(extensionPattern(marks: "xX")))\\z")

    private static func expression(_ pattern: String) -> NSRegularExpression {
        return try! NSRegularExpression(pattern: pattern)
    }

    private static func extensionPattern(marks: String) -> String {
        let label = #"(?:e?xt(?:ensi(?:o\u0301?|\u00F3))?n?|\uFF45?\uFF58\uFF54\uFF4E?|int|anexo|\uFF49\uFF4E\uFF54|["# + marks + #"\uFF58#\uFF03~\uFF5E])"#
        let labelled = #"[ \t,]*+"# + label + #"[.:\uFF0E]?+"#
        let comma = #"[ \t]*+,(?:[ \t,]*+(?<=,)[.:\uFF0E])?+"#
        return ";ext=([\(digit)]{1,7})|(?:\(labelled)|\(comma))[ \\t,-]*+([\(digit)]{1,7})#?|[- ]++([\(digit)]{1,5})#"
    }

    private static func candidate(_ text: String) -> String {
        let context = NSString(string: text).range(of: ";phone-context=")
        let number = context.location == NSNotFound ? firstNumber(in: text) : number(in: NSString(string: text), before: context)
        let subaddress = NSString(string: number).range(of: ";isub=")
        return subaddress.location == NSNotFound ? number : NSString(string: number).substring(to: subaddress.location)
    }

    private static func firstNumber(in text: String) -> String {
        guard let kept = meaningful.firstMatch(in: text) else { return "" }
        let next = secondNumber.firstMatch(in: text)
        return String(decoding: text.utf16.prefix(next.map { $0.range.location - 1 } ?? kept.range.length), as: UTF16.self)
    }

    private static func number(in text: NSString, before context: NSRange) -> String {
        let scheme = "tel:"
        let schemeIndex = text.range(of: scheme).location
        let start = (schemeIndex == NSNotFound ? -1 : schemeIndex) + scheme.count
        guard start <= context.location else { return "" }
        let number = text.substring(with: NSRange(location: start, length: context.location - start))
        let prefix = text.substring(from: NSMaxRange(context)).unicodeScalars.prefix { $0 != ";" }
        return prefix.first == "+" ? String(prefix) + number : number
    }

    private static func splitExtension(_ number: String) -> (String, String?) {
        guard let match = trailingExtension.firstMatch(in: number), let range = Range(match.range, in: number) else { return (number, nil) }
        let rest = String(number[..<range.lowerBound])
        let groups = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: number) }
        guard let digits = groups.first, viable.matches(rest) else { return (number, nil) }
        return (rest, String(number[digits]))
    }

    private static func normalized(_ number: String) -> String {
        let isVanity = number.unicodeScalars.filter { keypadDigit($0) != nil }.count > 2
        return number.unicodeScalars.reduce(into: "") { result, scalar in
            if let digit = Character(scalar).wholeNumberValue {
                result += String(digit)
            } else if isVanity, let digit = keypadDigit(scalar) {
                result += digit
            }
        }
    }

    private static func keypadDigit(_ scalar: Unicode.Scalar) -> String? {
        switch scalar {
        case "a"..."c", "A"..."C": return "2"
        case "d"..."f", "D"..."F": return "3"
        case "g"..."i", "G"..."I": return "4"
        case "j"..."l", "J"..."L": return "5"
        case "m"..."o", "M"..."O": return "6"
        case "p"..."s", "P"..."S": return "7"
        case "t"..."v", "T"..."V": return "8"
        case "w"..."z", "W"..."Z": return "9"
        default: return nil
        }
    }
}
