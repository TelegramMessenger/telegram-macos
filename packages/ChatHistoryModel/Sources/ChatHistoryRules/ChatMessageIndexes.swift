import Colors; import Foundation; import LoomCore; import PlatformServices
import Strings
import TelegramCore

public struct QuoteMessageIndex: Hashable {
    public let messageId: EngineMessage.Id
    public let index: Int
    public init(messageId: EngineMessage.Id, index: Int) { self.messageId = messageId; self.index = index }
}

public struct DetailsMessageIndex: Hashable {
    public let messageId: EngineMessage.Id
    public let index: Int
    public init(messageId: EngineMessage.Id, index: Int) { self.messageId = messageId; self.index = index }
}

public struct CodeSyntaxKey: Hashable {
    public let messageId: EngineMessage.Id
    public let range: NSRange
    public let language: String
    public let colors: [String: PlatformColor]
    public let code: String

    public init(messageId: EngineMessage.Id, range: NSRange, language: String, code: String = "", colors: [String: PlatformColor]) {
        self.messageId = messageId; self.range = range; self.language = language; self.colors = colors; self.code = code
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(messageId)
        hasher.combine(range)
        hasher.combine(language)
        hasher.combine(code)
    }
}

public struct CodeSyntaxResult: ValueEquatable {
    public typealias Highlight = (string: String, spans: [(range: NSRange, color: PlatformColor)])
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
