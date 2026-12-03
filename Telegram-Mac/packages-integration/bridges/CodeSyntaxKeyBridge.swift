import Cocoa
import Postbox
import CodeHighlightXPC
import InstantPageUI
import ChatHistoryModel

final class SyntaxterTheme {
    let dark: Bool
    let textColor: NSColor
    let textFont: NSFont
    let italicFont: NSFont
    let mediumFont: NSFont
    let colors: [String: NSColor]

    init(dark: Bool, textColor: NSColor, textFont: NSFont, italicFont: NSFont, mediumFont: NSFont, themeKeys: [String: NSColor]) {
        self.dark = dark
        self.textColor = textColor
        self.textFont = textFont
        self.italicFont = italicFont
        self.mediumFont = mediumFont
        self.colors = themeKeys
    }

    func color(for kind: CodeHighlightTokenKind) -> NSColor? {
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

final class CodeSyntax {
    private static var notificationPending = false
    private static var updatedKeys = Set<InstantPageCodeHighlightKey>()
    private static let attemptLock = NSLock()
    private static var layoutAttempts: [String: TimeInterval] = [:]
    private static var nextAttemptSweep: TimeInterval = 0

    static func language(_ value: String) -> String? {
        CodeHighlightLimits.normalizedLanguage(value)
    }

    static func initialize() {
        CodeHighlightClient.shared.prewarm()
    }

    static func syntax(code: String, language: String, theme: SyntaxterTheme, completion: @escaping (NSAttributedString?) -> Void) {
        CodeHighlightClient.shared.highlight(code: code, language: language) { spans in
            completion(spans.map { attributed(code: code, spans: $0, theme: theme) })
        }
    }

    static func cachedSyntax(code: String, language: String, theme: SyntaxterTheme) -> NSAttributedString? {
        guard let language = CodeHighlightLimits.normalizedLanguage(language),
              code.utf8.prefix(CodeHighlightLimits.maximumCodeBytes + 1).count <= CodeHighlightLimits.maximumCodeBytes else {
            return nil
        }
        if let spans = CodeHighlightClient.shared.cachedSpans(code: code, language: language) {
            return attributed(code: code, spans: spans, theme: theme)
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

    private static func attributed(code: String, spans: [CodeHighlightSpan], theme: SyntaxterTheme) -> NSAttributedString {
        guard spans.count <= CodeHighlightLimits.maximumSpans else {
            return NSAttributedString(string: code)
        }
        let result = NSMutableAttributedString(string: code)
        var previousEnd = 0
        for span in spans {
            let range = span.range
            guard range.location >= previousEnd, range.length > 0, range.location <= result.length, range.length <= result.length - range.location else {
                return NSAttributedString(string: code)
            }
            previousEnd = range.location + range.length
            if let color = theme.color(for: span.kind) {
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        return result
    }

    static func apply(_ code: NSAttributedString, to: NSMutableAttributedString, offset: Int) {
        guard offset >= 0, offset <= to.length, code.length <= to.length - offset,
              (to.string as NSString).substring(with: NSRange(location: offset, length: code.length)) == code.string else {
            return
        }
        code.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: code.length)) { value, range, _ in
            if let color = value as? NSColor {
                to.addAttribute(.foregroundColor, value: color, range: NSRange(location: offset + range.location, length: range.length))
            }
        }
    }
}

extension CodeSyntaxThemeKey {
    init(_ theme: SyntaxterTheme) {
        self.init(dark: theme.dark, textColor: theme.textColor, textFont: theme.textFont, italicFont: theme.italicFont, mediumFont: theme.mediumFont)
    }
}

extension CodeSyntaxKey {
    init(messageId: MessageId, range: NSRange, language: String, code: String, theme: SyntaxterTheme) {
        self.init(messageId: messageId, range: range, language: language, code: code, theme: CodeSyntaxThemeKey(theme))
    }
}
