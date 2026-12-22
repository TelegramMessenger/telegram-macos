import LoomCore; import Foundation; import Colors
import CodeHighlightXPC

public final class SyntaxterTheme {
    public let dark: Bool
    public let textColor: PlatformColor
    public let textFont: LoomFont
    public let italicFont: LoomFont
    public let mediumFont: LoomFont
    private let colors: [String: PlatformColor]

    public init(dark: Bool, textColor: PlatformColor, textFont: LoomFont, italicFont: LoomFont, mediumFont: LoomFont, themeKeys: [String: PlatformColor]) {
        self.dark = dark
        self.textColor = textColor
        self.textFont = textFont
        self.italicFont = italicFont
        self.mediumFont = mediumFont
        self.colors = themeKeys
    }

    func color(for kind: CodeHighlightTokenKind) -> PlatformColor? {
        if let color = colors[kind.themeKey] {
            return color
        }
        switch kind {
        case .functionDefinition:
            return colors["function"]
        case .function:
            return colors["function-definition"]
        case .regex, .variable:
            return colors["string"]
        case .important:
            return colors["keyword"]
        default:
            return nil
        }
    }
}

public struct CodeSyntaxToken: Equatable {
    public let offset: Int
    public let length: Int
    public let key: String
}

public final class CodeSyntax {
    private static var notificationPending = false
    private static var updatedKeys = Set<InstantPageCodeHighlightKey>()
    private static let attemptLock = NSLock()
    private static var layoutAttempts: [String: TimeInterval] = [:]
    private static var nextAttemptSweep: TimeInterval = 0

    public static func language(_ value: String) -> String? {
        CodeHighlightLimits.normalizedLanguage(value)
    }

    public static func syntax(code: String, language: String, theme: SyntaxterTheme, completion: @escaping (Highlight?) -> Void) {
        CodeHighlightClient.shared.highlight(code: code, language: language) { spans in
            completion(spans.map { highlight(code: code, spans: $0, theme: theme) })
        }
    }

    public static func cachedSyntax(code: String, language: String, theme: SyntaxterTheme) -> Highlight? {
        cachedSpans(code: code, language: language).map { highlight(code: code, spans: $0, theme: theme) }
    }

    public static func cachedTokens(code: String, language: String) -> [CodeSyntaxToken]? {
        cachedSpans(code: code, language: language).map { tokens(code: code, spans: $0) }
    }

    static func tokens(code: String, spans: [CodeHighlightSpan]) -> [CodeSyntaxToken] {
        let length = (code as NSString).length
        guard spans.count <= CodeHighlightLimits.maximumSpans else { return [] }
        var tokens: [CodeSyntaxToken] = []
        tokens.reserveCapacity(spans.count)
        var previousEnd = 0
        for span in spans {
            let range = span.range
            guard range.location >= previousEnd, range.length > 0, range.location <= length, range.length <= length - range.location else {
                return []
            }
            previousEnd = range.location + range.length
            tokens.append(CodeSyntaxToken(offset: range.location, length: range.length, key: span.kind.themeKey))
        }
        return tokens
    }

    private static func cachedSpans(code: String, language: String) -> [CodeHighlightSpan]? {
        guard let language = CodeHighlightLimits.normalizedLanguage(language),
              code.utf8.prefix(CodeHighlightLimits.maximumCodeBytes + 1).count <= CodeHighlightLimits.maximumCodeBytes else {
            return nil
        }
        if let spans = CodeHighlightClient.shared.cachedSpans(code: code, language: language) {
            return spans
        }
        guard let attempt = CodeHighlightClient.cacheKey(code: code, language: language) else {
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        attemptLock.lock()
        if now >= nextAttemptSweep {
            layoutAttempts = layoutAttempts.filter { now - $0.value < 300 }
            nextAttemptSweep = now + 1
        }
        let admitted = layoutAttempts[attempt] == nil
        if admitted {
            if layoutAttempts.count >= 4096, let oldest = layoutAttempts.min(by: { $0.value < $1.value })?.key {
                layoutAttempts.removeValue(forKey: oldest)
            }
            layoutAttempts[attempt] = now
        }
        attemptLock.unlock()
        guard admitted else {
            return nil
        }
        CodeHighlightClient.shared.highlight(code: code, language: language) { spans in
            guard spans != nil else {
                attemptLock.lock()
                if layoutAttempts[attempt] != nil {
                    layoutAttempts[attempt] = ProcessInfo.processInfo.systemUptime - 295
                }
                attemptLock.unlock()
                return
            }
            let updateKey = InstantPageCodeHighlightKey(code: code, language: language)
            DispatchQueue.main.async {
                updatedKeys.insert(updateKey)
                guard !notificationPending else {
                    return
                }
                notificationPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) {
                    notificationPending = false
                    let keys = updatedKeys
                    updatedKeys.removeAll()
                    NotificationCenter.default.post(name: instantPageCodeHighlightDidUpdate, object: keys)
                }
            }
        }
        return nil
    }

    static func highlight(code: String, spans: [CodeHighlightSpan], theme: SyntaxterTheme) -> Highlight {
        guard spans.count <= CodeHighlightLimits.maximumSpans else { return (code, []) }
        var colors: [(range: NSRange, color: PlatformColor)] = []
        let length = code.utf16.count
        var previousEnd = 0
        for span in spans {
            let range = span.range
            guard range.location >= previousEnd, range.length > 0, range.location <= length, range.length <= length - range.location else {
                return (code, [])
            }
            previousEnd = NSMaxRange(range)
            guard let color = theme.color(for: span.kind) else { continue }
            if let last = colors.last, last.color == color, NSMaxRange(last.range) == range.location {
                colors[colors.count - 1].range.length += range.length
            } else {
                colors.append((range, color))
            }
        }
        return (code, colors)
    }

    public typealias Highlight = (string: String, spans: [(range: NSRange, color: PlatformColor)])

    @discardableResult
    public static func apply(_ highlight: Highlight, to text: String, offset: Int, _ paint: (NSRange, PlatformColor) -> Void) -> Bool {
        let length = highlight.string.utf16.count
        let source = text as NSString
        guard offset >= 0, offset <= source.length, length <= source.length - offset,
              source.substring(with: NSRange(location: offset, length: length)).utf16.elementsEqual(highlight.string.utf16) else { return false }
        var end = 0
        for (range, _) in highlight.spans {
            guard range.location >= end, range.location <= length, range.length > 0, range.length <= length - range.location else { return false }
            end = NSMaxRange(range)
        }
        for (range, color) in highlight.spans {
            paint(NSRange(location: range.location + offset, length: range.length), color)
        }
        return true
    }
}
