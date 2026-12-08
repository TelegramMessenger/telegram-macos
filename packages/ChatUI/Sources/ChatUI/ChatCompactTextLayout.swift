import Cocoa
import CoreText
import LoomUI
import TGUIKit

enum ChatCompactTextLayout {
    struct Decorations {
        var strokeLinks: Bool
        var isDomainLink: (Any, String?) -> Bool
        var vouchedKeys: Set<String>
        var highlight: (range: NSRange, color: CGColor)?
    }

    static func singleLine(_ text: NSAttributedString) -> LoomHostTextLayout? {
        guard let host = body(withoutLinks(text), maxWidth: 10_000), host.lines.count == 1 else { return nil }
        return host
    }

    static func withoutLinks(_ text: NSAttributedString) -> NSAttributedString {
        guard text.containsAttribute(.link) else { return text }
        let copy = NSMutableAttributedString(attributedString: text)
        copy.removeAttribute(.link, range: NSRange(location: 0, length: copy.length))
        return copy
    }

    static func body(_ text: NSAttributedString, maxWidth: CGFloat, flush: CGFloat = 0, decorations: Decorations? = nil, maxLines: Int? = nil) -> LoomHostTextLayout? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }
        let typesetter: CTTypesetter
        if decorations != nil, text.containsAttribute(.strikethroughStyle) {
            let copy = NSMutableAttributedString(attributedString: text)
            copy.removeAttribute(.strikethroughStyle, range: NSRange(location: 0, length: copy.length))
            typesetter = CTTypesetterCreateWithAttributedString(copy)
        } else {
            typesetter = CTTypesetterCreateWithAttributedString(text)
        }
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(lineHeight * 0.12)
        var lines: [(line: CTLine, y: CGFloat, rtl: Bool)] = []
        var size = CGSize.zero
        var index = 0
        while index < text.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, index, Double(maxWidth))
            guard count > 0 else { break }
            var y = floor(size.height + lineHeight - spacing * 2)
            if !lines.isEmpty {
                y += spacing
                size.height += spacing
            }
            var line = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: index, length: count), 100)
            var used = count
            if let maxLines, lines.count == maxLines - 1, index + count < text.length {
                let rest = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: index, length: text.length - index), 100)
                let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: text.attributes(at: index + count - 1, effectiveRange: nil)))
                guard var truncated = CTLineCreateTruncatedLine(rest, Double(maxWidth), .end, token) else { return nil }
                var limit = maxWidth
                for _ in 0 ..< 4 {
                    let overflow = CGFloat(CTLineGetTypographicBounds(truncated, nil, nil, nil)) - maxWidth
                    guard overflow > 0, limit - overflow > 1, let narrower = CTLineCreateTruncatedLine(rest, Double(limit - overflow), .end, token) else { break }
                    limit -= overflow
                    truncated = narrower
                }
                line = truncated
                used = text.length - index
            }
            let width = line.chatTrimmedWidth
            size.height += lineHeight
            size.width = max(size.width, width)
            lines.append((line, y, line.chatFirstRunIsRTL))
            index += used
        }
        guard !lines.isEmpty else { return nil }
        size.height += spacing
        let origins = lines.map { entry in
            CGPoint(x: CGFloat(CTLineGetPenOffsetForFlush(entry.line, flush == 0 && entry.rtl ? 1 : flush, Double(size.width))), y: entry.y)
        }
        guard let decorations else {
            return LoomHostTextLayout(lines: lines.map(\.line), origins: origins, size: size, lineHeight: lineHeight,
                                      string: text, paletteIdentity: 0, supported: true)
        }
        var fills: [(rect: CGRect, color: CGColor)] = []
        var strokes: [(rect: CGRect, color: CGColor)] = []
        for (entry, origin) in zip(lines, origins) {
            let range = CTLineGetStringRange(entry.line)
            let lineRange = NSRange(location: range.location, length: range.length)
            text.enumerateAttributes(in: lineRange, options: []) { attributes, range, _ in
                let strikethrough = attributes[.strikethroughStyle] != nil
                let underline = attributes[.underlineStyle] != nil || attributes[TextInputAttributes.underline] != nil
                guard strikethrough || underline else { return }
                let color = (attributes[.foregroundColor] as? NSColor)?.cgColor ?? NSColor.textColor.cgColor
                for span in spans(entry.line, range: range) {
                    let lower = floor(span.minX)
                    let upper = ceil(span.maxX)
                    if strikethrough {
                        let runFont = (attributes[.font] as? NSFont) ?? font
                        let cap = CTFontGetCapHeight(runFont)
                        fills.append((CGRect(x: origin.x + lower, y: origin.y - cap / 2, width: upper - lower, height: .borderSize), color))
                    }
                    if underline {
                        fills.append((CGRect(x: origin.x + lower, y: origin.y + 1, width: upper - lower, height: .borderSize), color))
                    }
                }
            }
        }
        if let highlight = decorations.highlight {
            strokes += highlights(highlight.range, color: highlight.color, lines: lines.map(\.line), origins: origins, lineHeight: lineHeight)
        }
        if decorations.strokeLinks {
            let plain = text.string as NSString
            text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
                guard let value, decorations.isDomainLink(value, plain.substring(with: range)) else { return }
                let color = (text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)?.cgColor ?? NSColor.linkColor.cgColor
                for (entry, origin) in zip(lines, origins) {
                    for span in spans(entry.line, range: range) {
                        let left = floor(span.minX)
                        let right = ceil(span.maxX)
                        strokes.append((CGRect(x: origin.x + left, y: origin.y + 1, width: right - left, height: 1), color))
                    }
                }
            }
        }
        return LoomHostTextLayout(lines: lines.map(\.line), origins: origins, size: size, lineHeight: lineHeight,
                                  string: text, paletteIdentity: 0, supported: true, fills: fills, backgroundFills: strokes,
                                  vouchedKeys: decorations.vouchedKeys)
    }
}

extension ChatCompactTextLayout {
    static func plainValues(_ text: NSAttributedString, keeping keys: Set<String>) -> NSAttributedString {
        let copy = NSMutableAttributedString(attributedString: text)
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: []) { attributes, range, _ in
            for (key, value) in attributes where !keys.contains(key.rawValue) && !isPlainValue(value) {
                copy.removeAttribute(key, range: range)
            }
        }
        return copy
    }

    private static func isPlainValue(_ value: Any) -> Bool {
        switch value {
        case is NSFont, is NSColor, is NSNumber, is NSString, is NSURL, is NSParagraphStyle:
            return true
        default:
            let type = CFGetTypeID(value as CFTypeRef)
            return type == CTFontGetTypeID() || type == CGColor.typeID
        }
    }

    static func highlights(_ range: NSRange, color: CGColor, lines: [CTLine], origins: [CGPoint], lineHeight: CGFloat) -> [(rect: CGRect, color: CGColor)] {
        var result: [(rect: CGRect, color: CGColor)] = []
        for (line, origin) in zip(lines, origins) {
            let found = spans(line, range: range)
            guard !found.isEmpty else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            for span in found {
                let rect = CGRect(x: origin.x + span.minX, y: origin.y - lineHeight + lineHeight * 0.12, width: span.maxX - span.minX, height: lineHeight + ceil(descent - leading))
                result.append((rect, color))
            }
        }
        return result
    }

    static func spans(_ line: CTLine, range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        var result: [(minX: CGFloat, maxX: CGFloat)] = []
        var runStart: CGFloat = 0
        for run in line.chatGlyphRuns {
            let runMin = runStart
            let runMax = runStart + CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
            runStart = runMax
            let cf = CTRunGetStringRange(run)
            let start = max(range.location, cf.location)
            let end = min(range.location + range.length, cf.location + cf.length)
            guard start < end else { continue }
            let rightToLeft = CTRunGetStatus(run).contains(.rightToLeft)
            let leading = start == cf.location ? (rightToLeft ? runMax : runMin) : CTLineGetOffsetForStringIndex(line, start, nil)
            let trailing = end == cf.location + cf.length ? (rightToLeft ? runMin : runMax) : CTLineGetOffsetForStringIndex(line, end, nil)
            let span = (minX: min(leading, trailing), maxX: max(leading, trailing))
            if let last = result.last, abs(last.maxX - span.minX) < 0.5 {
                result[result.count - 1].maxX = span.maxX
            } else {
                result.append(span)
            }
        }
        return result
    }
}

extension CTLine {
    @inline(__always)
    var chatGlyphRuns: [CTRun] {
        CTLineGetGlyphRuns(self) as! [CTRun]
    }

    @inline(__always)
    var chatFirstRunIsRTL: Bool {
        guard let first = (CTLineGetGlyphRuns(self) as NSArray).firstObject else { return false }
        return CTRunGetStatus(first as! CTRun).contains(.rightToLeft)
    }

    @inline(__always)
    var chatRawTrimmedWidth: Double {
        CTLineGetTypographicBounds(self, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(self)
    }

    @inline(__always)
    var chatTrimmedWidth: CGFloat {
        ceil(CGFloat(chatRawTrimmedWidth))
    }
}

private extension NSAttributedString {
    func containsAttribute(_ key: NSAttributedString.Key) -> Bool {
        var found = false
        enumerateAttribute(key, in: NSRange(location: 0, length: length), options: .longestEffectiveRangeNotRequired) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}
