import Foundation
import LoomCore

private extension NSMutableAttributedString {
    func replaceUnits(in range: NSRange, with text: String) {
        #if canImport(ObjectiveC)
        replaceCharacters(in: range, with: text)
        #else
        guard range.length > 0 else { return }
        let end = NSMaxRange(range), whole = NSAttributedString(attributedString: self)
        setAttributedString(whole.attributedSubstring(from: NSRange(location: 0, length: range.location)))
        append(NSAttributedString(string: text, attributes: whole.attributes(at: range.location, effectiveRange: nil)))
        append(whole.attributedSubstring(from: NSRange(location: end, length: whole.length - end)))
        #endif
    }
}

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
                result.replaceUnits(in: range, with: text)
            }
        }
        return result
    }
}

enum InputTextTokenRanges {
    private enum ClipboardAction: String {
        case native, copyAttributed, copyExpanded, copyThenDelete, plain, handled
    }

    private static let runtime = EditableInputToken.document.map { LoomRuntime(document: $0, lazy: true, trust: .app) }
    private static let lock = NSLock()

    static func edit(_ range: NSRange, tokens: [NSRange]) -> NSRange {
        adjust(range, from: nil, tokens: tokens)
    }

    static func selection(_ proposed: NSRange, from old: NSRange, tokens: [NSRange]) -> NSRange {
        adjust(proposed, from: old.location, tokens: tokens)
    }

    static func copy(_ selection: NSRange, tokens: [NSRange], hasDelegate: Bool, offerAttributed: () -> Bool,
                     offerExpanded: () -> (NSAttributedString, Bool), publishPlain: (String) -> Void, native: () -> Void) {
        switch clipboardRoute(selection, tokens: tokens, isCut: false, hasDelegate: hasDelegate) {
        case .copyAttributed:
            if clipboardAction("clipboardCopyResult", [.bool(false), .bool(offerAttributed())]) == .native {
                native()
            }
        case .copyExpanded:
            let (copied, accepted) = offerExpanded()
            if clipboardAction("clipboardCopyResult", [.bool(true), .bool(accepted)]) == .plain {
                publishPlain(copied.string)
            }
        case .native:
            native()
        default:
            break
        }
    }

    static func cut(_ selection: NSRange, tokens: [NSRange], copy: () -> Void, delete: () -> Void, native: () -> Void) {
        switch clipboardRoute(selection, tokens: tokens, isCut: true, hasDelegate: false) {
        case .copyThenDelete:
            copy()
            delete()
        case .native:
            native()
        default:
            break
        }
    }

    private static func clipboardRoute(_ selection: NSRange, tokens: [NSRange], isCut: Bool, hasDelegate: Bool) -> ClipboardAction {
        clipboardAction("clipboardOperation", [bounds(selection) ?? .null, .list(tokens.compactMap(bounds)), .bool(isCut), .bool(hasDelegate)])
    }

    private static func clipboardAction(_ handler: String, _ arguments: [Value]) -> ClipboardAction {
        guard let runtime else { return .handled }
        lock.lock()
        defer { lock.unlock() }
        guard runtime.handle(handler, arguments), let action = runtime.value(of: "clipboardAction")?.asString else { return .handled }
        return ClipboardAction(rawValue: action) ?? .handled
    }

    private static func adjust(_ range: NSRange, from oldLocation: Int?, tokens: [NSRange]) -> NSRange {
        guard !tokens.isEmpty, let runtime, let proposed = bounds(range) else { return range }
        let arguments: [Value] = [proposed, oldLocation.map(Value.int) ?? .null, .list(tokens.compactMap(bounds))]
        lock.lock()
        defer { lock.unlock() }
        runtime.set("adjustedRange", .null)
        guard runtime.handle("adjustRange", arguments),
              let result = runtime.value(of: "adjustedRange")?.asList, result.count == 2,
              let lower = result[0].asInt, let upper = result[1].asInt, lower >= 0, upper >= lower else { return range }
        return NSRange(location: lower, length: upper - lower)
    }

    private static func bounds(_ range: NSRange) -> Value? {
        guard range.location >= 0, range.location != NSNotFound,
              range.length >= 0, range.length <= Int.max - range.location else { return nil }
        return [.int(range.location), .int(NSMaxRange(range))]
    }
}
