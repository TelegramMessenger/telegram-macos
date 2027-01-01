import Foundation
import TelegramRust

public enum CodeHighlightTokenKind: String, CaseIterable {
    case comment, blockComment = "block-comment", prolog, doctype, cdata, punctuation, property, tag, boolean, number, constant, symbol, deleted, selector, attributeName = "attr-name", string, char, builtin, inserted, `operator`, entity, url, atrule, attributeValue = "attr-value", keyword, functionDefinition = "function-definition", className = "class-name", function, regex, important, variable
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

    public static func normalizedLanguage(_ language: String) -> String? {
        guard !language.isEmpty, language.utf8.prefix(65).count <= 64 else { return nil }
        var result = [UInt8](repeating: 0, count: 65)
        guard telegram_code_highlight_language(0, Array(language.utf8), language.utf8.count, &result, 65) == TELEGRAM_RUST_DONE else { return nil }
        return String(decoding: result.prefix(while: { $0 != 0 }), as: UTF8.self)
    }

    static func isValidReply(_ reply: Data, code: some Collection<UInt8>) -> Bool {
        var input: [UInt8] = [3]
        input.reserveCapacity(5 + code.count + reply.count)
        input.append(counted: code)
        input.append(contentsOf: reply)
        return telegram_helper_rules(0, input, input.count).bytes != nil
    }

    public static func decode(_ data: Data, code: String) -> [CodeHighlightSpan]? {
        isValidReply(data, code: code.utf8) ? unpack(data) : nil
    }

    package static func unpack(_ data: Data) -> [CodeHighlightSpan] {
        let bytes = [UInt8](data)
        func word(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
        }
        let kinds = CodeHighlightTokenKind.allCases
        return (0 ..< bytes.count / 12).map { index in
            let offset = index * 12
            return CodeHighlightSpan(range: NSRange(location: Int(word(offset)), length: Int(word(offset + 4))), kind: kinds[Int(word(offset + 8)) - 1])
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
