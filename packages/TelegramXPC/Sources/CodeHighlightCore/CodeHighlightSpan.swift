import Foundation

public enum CodeHighlightTokenKind: UInt32, CaseIterable {
    case comment = 1, blockComment, prolog, doctype, cdata, punctuation, property, tag, boolean, number, constant, symbol, deleted, selector, attributeName, string, char, builtin, inserted, `operator`, entity, url, atrule, attributeValue, keyword, functionDefinition, className, function, regex, important, variable

    public var themeKey: String {
        switch self {
        case .comment: return "comment"
        case .blockComment: return "block-comment"
        case .prolog: return "prolog"
        case .doctype: return "doctype"
        case .cdata: return "cdata"
        case .punctuation: return "punctuation"
        case .property: return "property"
        case .tag: return "tag"
        case .boolean: return "boolean"
        case .number: return "number"
        case .constant: return "constant"
        case .symbol: return "symbol"
        case .deleted: return "deleted"
        case .selector: return "selector"
        case .attributeName: return "attr-name"
        case .string: return "string"
        case .char: return "char"
        case .builtin: return "builtin"
        case .inserted: return "inserted"
        case .operator: return "operator"
        case .entity: return "entity"
        case .url: return "url"
        case .atrule: return "atrule"
        case .attributeValue: return "attr-value"
        case .keyword: return "keyword"
        case .functionDefinition: return "function-definition"
        case .className: return "class-name"
        case .function: return "function"
        case .regex: return "regex"
        case .important: return "important"
        case .variable: return "variable"
        }
    }
}

public struct CodeHighlightSpan: Equatable {
    public let range: NSRange
    public let kind: CodeHighlightTokenKind

    public init(range: NSRange, kind: CodeHighlightTokenKind) {
        self.range = range
        self.kind = kind
    }
}

public enum CodeHighlightLimits {
    public static let maximumCodeBytes = 64 * 1024
    public static let maximumSpans = 16 * 1024
    public static let maximumReplyBytes = maximumSpans * 12
    public static let watchdog: TimeInterval = 0.75

    private static let grammarIDsByLabel = ["c++": "cpp", "c#": "csharp", "f#": "fsharp"]

    public static func normalizedLanguage(_ language: String) -> String? {
        guard !language.isEmpty, language.utf8.prefix(65).count <= 64 else { return nil }
        let normalized = language.lowercased()
        let isDiff = normalized.hasPrefix("diff-")
        let label = isDiff ? String(normalized.dropFirst(5)) : normalized
        let grammar = grammarIDsByLabel[label] ?? label
        guard CodeHighlightLanguages.supported.contains(grammar) else { return nil }
        return isDiff ? "diff-" + grammar : grammar
    }

    public static func validInput(code: String, language: String) -> Bool {
        return code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes && normalizedLanguage(language) != nil
    }

    public static func decode(_ data: Data, code: String) -> [CodeHighlightSpan]? {
        guard data.count <= maximumSpans * 12, data.count % 12 == 0,
              code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes else { return nil }
        let count = data.count / 12
        var words = [UInt32](repeating: 0, count: count * 3)
        for (i, byte) in [UInt8](data).enumerated() { words[i / 4] |= UInt32(byte) << UInt32(i % 4 * 8) }
        guard validate(words: words, count: count, code: code) else { return nil }
        var spans: [CodeHighlightSpan] = []
        spans.reserveCapacity(count)
        for i in stride(from: 0, to: words.count, by: 3) {
            guard let kind = CodeHighlightTokenKind(rawValue: words[i + 2]) else { return nil }
            spans.append(CodeHighlightSpan(range: NSRange(location: Int(words[i]), length: Int(words[i + 1])), kind: kind))
        }
        return spans
    }

    public static func validate(words: [UInt32], count: Int, code: String) -> Bool {
        guard count <= words.count / 3, code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes else { return false }
        return validateRanges(in: code, count: count) { index in
            let base = index * 3
            guard CodeHighlightTokenKind(rawValue: words[base + 2]) != nil else { return nil }
            return NSRange(location: Int(words[base]), length: Int(words[base + 1]))
        }
    }

    public static func validateRanges(in code: String, count: Int, rangeAt: (Int) -> NSRange?) -> Bool {
        guard count >= 0, count <= maximumSpans else { return false }
        let unitCount = code.utf16.count
        let units = unitCount == code.utf8.count ? [] : Array(code.utf16)
        func boundary(_ index: Int) -> Bool {
            return units.isEmpty || index == 0 || index == unitCount || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
        }
        var previousEnd = 0
        for index in 0 ..< count {
            guard let range = rangeAt(index), range.length > 0, range.location >= previousEnd, range.location <= unitCount,
                  range.length <= unitCount - range.location, boundary(range.location), boundary(NSMaxRange(range)) else { return false }
            previousEnd = NSMaxRange(range)
        }
        return true
    }
}
