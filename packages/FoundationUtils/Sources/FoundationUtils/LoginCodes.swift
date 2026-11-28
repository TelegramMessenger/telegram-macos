import Foundation

private let loginCodeDigitsRegex = try! NSRegularExpression(pattern: #"\d[\d\-]{2,}"#, options: [])
private let loginCodeTokenRegex = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_\-])[A-Za-z0-9_\-]{5,64}(?![A-Za-z0-9_\-])"#, options: [])

private func isLoginCodeToken(_ token: String, afterColon: Bool) -> Bool {
    var digits = 0
    var upper = 0
    var lower = 0
    var innerUpper = 0
    for (index, scalar) in token.unicodeScalars.enumerated() {
        switch scalar.value {
        case 0x30 ... 0x39:
            digits += 1
        case 0x41 ... 0x5A:
            upper += 1
            if index > 0 {
                innerUpper += 1
            }
        case 0x61 ... 0x7A:
            lower += 1
        default:
            break
        }
    }
    let letters = upper + lower
    if digits > 0 && letters > 0 {
        return true
    }
    if afterColon && digits == 0 {
        if lower == 0 && upper >= 5 {
            return true
        }
        if token.count >= 6 && innerUpper > 0 && lower > 0 {
            return true
        }
    }
    return false
}

public func loginCodeRanges(in text: String) -> [NSRange] {
    let string = text as NSString
    let full = NSRange(location: 0, length: string.length)
    var ranges: [NSRange] = loginCodeDigitsRegex.matches(in: text, options: [], range: full).map { $0.range }
    for match in loginCodeTokenRegex.matches(in: text, options: [], range: full) {
        let range = match.range
        let afterColon = range.location >= 2 && string.substring(with: NSRange(location: range.location - 2, length: 2)) == ": "
        if isLoginCodeToken(string.substring(with: range), afterColon: afterColon) {
            ranges.append(range)
        }
    }
    ranges.sort { $0.location < $1.location }
    var merged: [NSRange] = []
    for range in ranges {
        if let last = merged.last, range.location <= NSMaxRange(last) {
            merged[merged.count - 1] = NSUnionRange(last, range)
        } else {
            merged.append(range)
        }
    }
    return merged
}
