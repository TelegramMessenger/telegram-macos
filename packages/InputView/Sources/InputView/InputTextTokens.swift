import Foundation

public final class InputTextTokens {
    public let pattern: NSRegularExpression
    public let title: (String) -> String?
    public let accessibilityLabel: (String) -> String?
    public let expanded: (String) -> String?
    public let collapse: (String) -> String?

    public init(pattern: NSRegularExpression, title: @escaping (String) -> String?, accessibilityLabel: @escaping (String) -> String?, expanded: @escaping (String) -> String?, collapse: @escaping (String) -> String? = { _ in nil }) {
        self.pattern = pattern
        self.title = title
        self.accessibilityLabel = accessibilityLabel
        self.expanded = expanded
        self.collapse = collapse
    }

    public func ranges(in string: String) -> [NSRange] {
        let nsString = string as NSString
        return pattern.matches(in: string, range: NSRange(location: 0, length: nsString.length)).map(\.range).filter { range in
            title(nsString.substring(with: range)) != nil
        }
    }

    public func expandedText(_ attributedString: NSAttributedString) -> NSAttributedString {
        let string = attributedString.string
        let ranges = self.ranges(in: string)
        guard !ranges.isEmpty else {
            return attributedString
        }
        let result = NSMutableAttributedString(attributedString: attributedString)
        let nsString = string as NSString
        for range in ranges.reversed() {
            if let text = expanded(nsString.substring(with: range)) {
                result.replaceCharacters(in: range, with: text)
            }
        }
        return result
    }
}

public enum InputTextTokenRanges {
    public static func edit(_ range: NSRange, tokens: [NSRange]) -> NSRange {
        var result = range
        for token in tokens.sorted(by: { $0.location < $1.location }) {
            let tokenEnd = token.location + token.length
            if result.length == 0 {
                if result.location > token.location && result.location < tokenEnd {
                    result = NSRange(location: tokenEnd, length: 0)
                }
            } else {
                let resultEnd = result.location + result.length
                if result.location < tokenEnd && resultEnd > token.location {
                    let lower = min(result.location, token.location)
                    let upper = max(resultEnd, tokenEnd)
                    result = NSRange(location: lower, length: upper - lower)
                }
            }
        }
        return result
    }

    public static func selection(_ proposed: NSRange, from old: NSRange, tokens: [NSRange]) -> NSRange {
        if proposed.length > 0 {
            return edit(proposed, tokens: tokens)
        }
        for token in tokens {
            let tokenEnd = token.location + token.length
            guard proposed.location > token.location && proposed.location < tokenEnd else {
                continue
            }
            if proposed.location > old.location {
                return NSRange(location: tokenEnd, length: 0)
            }
            if proposed.location < old.location {
                return NSRange(location: token.location, length: 0)
            }
            let toStart = proposed.location - token.location
            let toEnd = tokenEnd - proposed.location
            return NSRange(location: toStart <= toEnd ? token.location : tokenEnd, length: 0)
        }
        return proposed
    }
}
