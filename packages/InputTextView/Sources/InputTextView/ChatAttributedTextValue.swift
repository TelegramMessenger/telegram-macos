import Cocoa
import InlineStickerLayer
import InputView
import LoomUI; import PlatformServices; import FoundationUtils

public struct ChatAttributedTextValue: ChatTextValue {
    private let text: NSAttributedString

    public init(_ text: NSAttributedString) {
        self.text = text
    }

    public var string: String { text.string }

    public var attributed: NSAttributedString { text }

    public var linkRuns: [(range: NSRange, value: Any)] {
        var result: [(range: NSRange, value: Any)] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let value { result.append((range, value)) }
        }
        return result
    }

    public var spoilerRanges: [NSRange] {
        var result: [NSRange] = []
        text.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { result.append(range) }
        }
        return result
    }

    public var spoken: String { SpokenText.spokenText(text) }

    public var substitutions: [(range: NSRange, original: String)] {
        var result: [(range: NSRange, original: String)] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length), options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
            if let emoji = (value as? EmbeddedCustomEmojiAttributeValue)?.customEmojiAttribute?.emoji, !emoji.isEmpty { result.append((range, emoji)) }
        }
        return result
    }

    public func color(at index: Int) -> PlatformColor? {
        guard index >= 0, index < text.length else { return nil }
        return (text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor).map { PlatformColor($0) }
    }

    public var markKeys: Set<String> {
        var keys: Set<String> = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, _ in
            for key in attributes.keys { keys.insert(key.rawValue) }
        }
        return keys
    }

    public var dateRuns: [(range: NSRange, data: TextViewFormattedDateData)] {
        var result: [(range: NSRange, data: TextViewFormattedDateData)] = []
        text.enumerateAttribute(TextInputAttributes.formattedDate, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let data = value as? TextViewFormattedDateData { result.append((range, data)) }
        }
        return result
    }

    private func value(_ key: NSAttributedString.Key, at index: Int) -> (value: Any, range: NSRange)? {
        guard index >= 0, index < text.length else { return nil }
        var range = NSRange(location: NSNotFound, length: 0)
        let attributes = text.attributes(at: index, effectiveRange: &range)
        return attributes[key].map { ($0, range) }
    }

    public func link(at index: Int) -> (value: Any, range: NSRange)? {
        value(.link, at: index)
    }

    public func textUrl(at index: Int) -> String? {
        (value(TextInputAttributes.textUrl, at: index)?.value as? TextInputTextUrlAttribute)?.url
    }

    public func formattedDate(at index: Int) -> (data: TextViewFormattedDateData, range: NSRange)? {
        guard let found = value(TextInputAttributes.formattedDate, at: index), let data = found.value as? TextViewFormattedDateData else { return nil }
        return (data, found.range)
    }

    public func quoteRange(at index: Int) -> NSRange? {
        guard index >= 0, index < text.length,
              let block = text.attribute(TextInputAttributes.quote, at: index, effectiveRange: nil) as? TextViewBlockQuoteData else { return nil }
        var union: NSRange?
        text.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value as? TextViewBlockQuoteData === block {
                union = union.map { NSUnionRange($0, range) } ?? range
            }
        }
        return union
    }

    public func substitutionRange(at index: Int) -> NSRange? {
        guard index >= 0, index < text.length else { return nil }
        let rest = NSMakeRange(index, text.length - index)
        var run = NSRange(location: NSNotFound, length: 0)
        if text.attribute(TextInputAttributes.customEmoji, at: index, longestEffectiveRange: &run, in: rest) != nil
            || text.attribute(TextInputAttributes.formattedDate, at: index, longestEffectiveRange: &run, in: rest) != nil {
            return run
        }
        return nil
    }

    public func copy(_ range: NSRange, trims: Bool, linkURL: (Any) -> String?) -> ChatTextCopy? {
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= text.length else { return nil }
        let fragment = text.attributedSubstring(from: range)
        return Self.legacy(trims ? Self.trimmed(fragment) : fragment, linkURL: linkURL).copy
    }

    public static func legacy(_ string: NSAttributedString, linkURL: (Any) -> String?) -> (copy: ChatTextCopy, rtf: NSAttributedString) {
        let modified = NSMutableAttributedString(attributedString: chatTextInputCopyText(string))
        var replaceRanges: [(NSRange, String)] = []
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: [.reverse]) { attributes, range, _ in
            if let value = attributes[.link], let url = linkURL(value), url != (modified.string as NSString).substring(with: range) {
                modified.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: url), range: range)
            }
            if let sticker = attributes[TextInputAttributes.embedded] as? InlineStickerItem, case let .attribute(emoji) = sticker.source {
                modified.addAttribute(TextInputAttributes.customEmoji, value: TextInputTextCustomEmojiAttribute(fileId: emoji.fileId, file: emoji.file, emoji: emoji.emoji), range: range)
                replaceRanges.append((range, emoji.emoji))
            }
        }
        for (range, emoji) in replaceRanges.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            modified.replaceCharacters(in: range, with: emoji)
        }
        return (ChatTextCopy(text: modified.string, attributes: chatTextAttributes(from: modified)), modified)
    }

    public static func trimmed(_ string: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: string)
        ChatTextCopy.separate(result.mutableString)
        var first = result.mutableString.rangeOfCharacter(from: .whitespacesAndNewlines)
        while result.length > 0, first.location == 0 {
            result.deleteCharacters(in: NSRange(location: 0, length: 1))
            first = result.mutableString.rangeOfCharacter(from: .whitespacesAndNewlines)
        }
        while result.length > 0 {
            let swift = result.string
            guard swift.rangeOfCharacter(from: .whitespacesAndNewlines, options: [], range: swift.index(before: swift.endIndex) ..< swift.endIndex) != nil else { break }
            result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
        }
        return result
    }
}

extension ChatTextValue {
    public func doubleClick(at index: Int) -> NSRange {
        NSAttributedString(string: string).doubleClick(at: index)
    }

    public func paragraphRange(at index: Int) -> NSRange {
        let text = string as NSString
        let length = text.length
        var first = index, last = index
        var firstFound = false, lastFound = false
        if let block = quoteRange(at: index) {
            first = block.location - 1
            last = NSMaxRange(block) + 1
            firstFound = true
            lastFound = true
        }
        while (first > 0 && !firstFound) || (last < length - 1 && !lastFound) {
            firstFound = text.substring(with: NSMakeRange(first, 1)) == "\n"
            lastFound = text.substring(with: NSMakeRange(last, 1)) == "\n"
            if first > 0, !firstFound { first -= 1 }
            if last < length - 1, !lastFound { last += 1 }
        }
        if lastFound { last = max(min(last, length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, length - 1) }
        let location = max(0, min(first, length))
        return NSMakeRange(location, max(0, min(last + 1 - first, length - location)))
    }

    public func wordRange(at startIndex: Int) -> NSRange? {
        let text = string as NSString
        let length = text.length
        var prev = startIndex
        var next = startIndex
        var range = NSMakeRange(startIndex, 1)
        if let link = link(at: startIndex), link.range.location != NSNotFound {
            return link.range
        }
        let char = text.substring(with: range) as NSString
        if char == "" { return nil }
        let tidyChar = char.trimmingCharacters(in: .alphanumerics)
        let valid = tidyChar == "" || tidyChar == "_" || tidyChar == "\u{FFFD}"
        if let block = quoteRange(at: startIndex) {
            range = block
        } else {
            while valid {
                let tidyPrev = text.substring(with: NSMakeRange(prev, 1)).trimmingCharacters(in: .alphanumerics)
                let tidyNext = text.substring(with: NSMakeRange(next, 1)).trimmingCharacters(in: .alphanumerics)
                var prevValid = (tidyPrev == "" || tidyPrev == "_" || tidyPrev == "\u{FFFD}") && quoteRange(at: prev) == nil
                var nextValid = (tidyNext == "" || tidyNext == "_" || tidyNext == "\u{FFFD}") && quoteRange(at: next) == nil
                if prevValid && prev > 0 { prev -= 1 }
                if nextValid && next < length - 1 { next += 1 }
                range.location = prevValid ? prev : prev + 1
                range.length = next - range.location
                if prev == 0 { prevValid = false }
                if next == length - 1 {
                    nextValid = false
                    let nextTidy = text.substring(with: NSMakeRange(next, 1)).trimmingCharacters(in: .alphanumerics)
                    if nextTidy == "" || nextTidy == "_" || nextTidy == "\u{FFFD}" { range.length += 1 }
                }
                if !prevValid && !nextValid { break }
            }
        }
        return NSMakeRange(max(range.location, 0), min(max(range.length, 0), length))
    }
}
