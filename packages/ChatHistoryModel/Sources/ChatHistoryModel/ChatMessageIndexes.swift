import Foundation
import Strings
import Postbox
import TelegramCore

public struct QuoteMessageIndex: Hashable {
    public let messageId: MessageId
    public let index: Int
    public init(messageId: MessageId, index: Int) { self.messageId = messageId; self.index = index }
}

public struct DetailsMessageIndex: Hashable {
    public let messageId: MessageId
    public let index: Int
    public init(messageId: MessageId, index: Int) { self.messageId = messageId; self.index = index }
}

public struct CodeSyntaxFontKey: Hashable {
    public let name: String
    public let size: Double

    public init(name: String, size: Double) {
        self.name = name
        self.size = size
    }
}

public struct CodeSyntaxThemeKey: Hashable {
    public let dark: Bool
    public let textColor: UInt32
    public let textFont: CodeSyntaxFontKey
    public let italicFont: CodeSyntaxFontKey
    public let mediumFont: CodeSyntaxFontKey

    public init(dark: Bool, textColor: UInt32, textFont: CodeSyntaxFontKey, italicFont: CodeSyntaxFontKey, mediumFont: CodeSyntaxFontKey) {
        self.dark = dark; self.textColor = textColor; self.textFont = textFont; self.italicFont = italicFont; self.mediumFont = mediumFont
    }
}

public struct CodeSyntaxKey: Hashable {
    public let messageId: MessageId
    public let range: NSRange
    public let language: String
    public let theme: CodeSyntaxThemeKey
    public let code: String

    public init(messageId: MessageId, range: NSRange, language: String, code: String = "", theme: CodeSyntaxThemeKey) {
        self.messageId = messageId; self.range = range; self.language = language; self.theme = theme; self.code = code
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(messageId)
        hasher.combine(range)
        hasher.combine(language)
        hasher.combine(code)
        hasher.combine(theme.textColor)
    }
}

public struct CodeSyntaxResult: ValueEquatable {
    public typealias Highlight = (string: String, spans: [(range: NSRange, color: UInt32)])
    public let highlight: Highlight?
    public let estimatedBytes: Int

    public init(highlight: Highlight?) {
        self.highlight = highlight
        self.estimatedBytes = (highlight?.string.utf16.count ?? 0) * 2 + (highlight?.spans.count ?? 0) * 128 + 256
    }

    public func isValueEqual(to other: CodeSyntaxResult) -> Bool {
        guard let lhs = highlight, let rhs = other.highlight else { return highlight == nil && other.highlight == nil }
        return lhs.string.utf16.elementsEqual(rhs.string.utf16) && lhs.spans.elementsEqual(rhs.spans, by: ==)
    }
}

public struct CodeSyntaxCache: ValueEquatable {
    public private(set) var values: [CodeSyntaxKey: CodeSyntaxResult] = [:]
    public private(set) var byteCount = 0
    private var costs: [CodeSyntaxKey: Int] = [:]
    private var access: [CodeSyntaxKey: UInt64] = [:]
    private var sequence: UInt64 = 0
    private let maximumCount: Int
    private let maximumBytes: Int

    public init(maximumCount: Int = 256, maximumBytes: Int = 8 * 1024 * 1024) {
        self.maximumCount = max(1, maximumCount)
        self.maximumBytes = max(1, maximumBytes)
    }

    public mutating func touch(_ key: CodeSyntaxKey) -> Bool {
        guard values[key] != nil else { return false }
        sequence &+= 1
        access[key] = sequence
        return true
    }

    public mutating func remove(_ key: CodeSyntaxKey) {
        values.removeValue(forKey: key)
        access.removeValue(forKey: key)
        byteCount -= costs.removeValue(forKey: key) ?? 0
    }

    public mutating func insert(_ result: CodeSyntaxResult, for key: CodeSyntaxKey) {
        guard result.highlight != nil else { remove(key); return }
        for obsolete in values.keys where obsolete.messageId == key.messageId && obsolete.range == key.range { remove(obsolete) }
        let cost = result.estimatedBytes + key.code.utf8.count + key.language.utf8.count + 256
        guard cost <= maximumBytes else { return }
        while values.count >= maximumCount || byteCount > maximumBytes - cost {
            guard let oldest = access.min(by: { $0.value < $1.value })?.key else { break }
            remove(oldest)
        }
        values[key] = result
        costs[key] = cost
        byteCount += cost
        _ = touch(key)
    }

    public func isValueEqual(to other: CodeSyntaxCache) -> Bool { values == other.values }
}
