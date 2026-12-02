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
        guard let decorations, !lines.contains(where: \.rtl) else {
            return LoomHostTextLayout(lines: lines.map(\.line), origins: origins, size: size, lineHeight: lineHeight,
                                      string: text, paletteIdentity: 0, supported: true)
        }
        var fills: [(rect: CGRect, color: CGColor)] = []
        var strokes: [(rect: CGRect, color: CGColor)] = []
        for (entry, origin) in zip(lines, origins) {
            let range = CTLineGetStringRange(entry.line)
            let lineRange = NSRange(location: range.location, length: range.length)
            text.enumerateAttributes(in: lineRange, options: []) { attributes, range, _ in
                let lower = floor(CTLineGetOffsetForStringIndex(entry.line, range.location, nil))
                let upper = ceil(CTLineGetOffsetForStringIndex(entry.line, range.location + range.length, nil))
                let x = origin.x + min(lower, upper)
                let color = (attributes[.foregroundColor] as? NSColor)?.cgColor ?? NSColor.textColor.cgColor
                if attributes[.strikethroughStyle] != nil {
                    let runFont = (attributes[.font] as? NSFont) ?? font
                    let cap = CTFontGetCapHeight(runFont)
                    fills.append((CGRect(x: x, y: origin.y - cap / 2, width: abs(upper - lower), height: .borderSize), color))
                }
                if attributes[.underlineStyle] != nil || attributes[TextInputAttributes.underline] != nil {
                    fills.append((CGRect(x: x, y: origin.y + 1, width: abs(upper - lower), height: .borderSize), color))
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
                    let cf = CTLineGetStringRange(entry.line)
                    let part = NSIntersectionRange(range, NSRange(location: cf.location, length: cf.length))
                    guard part.length != 0 else { continue }
                    let left = part.location != cf.location ? floor(CTLineGetOffsetForStringIndex(entry.line, part.location, nil)) : 0
                    let right = ceil(CTLineGetOffsetForStringIndex(entry.line, part.location + part.length, nil))
                    strokes.append((CGRect(x: origin.x + left, y: origin.y + 1, width: right - left, height: 1), color))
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
        var rest = range
        for (line, origin) in zip(lines, origins) {
            let cf = CTLineGetStringRange(line)
            let lineRange = NSRange(location: cf.location, length: cf.length)
            guard lineRange.intersection(rest) != nil else { continue }
            let begin = rest.location
            let length = min(lineRange.length + lineRange.location - begin, rest.length)
            rest.length -= length
            rest.location += length
            let end = min(begin + length, lineRange.location + lineRange.length)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let start = CTLineGetOffsetForStringIndex(line, begin, nil)
            var finish = CTLineGetOffsetForStringIndex(line, end, nil)
            if begin < end {
                var index = end - 1
                while finish == 0 && index > 0 {
                    finish = CTLineGetOffsetForStringIndex(line, index, nil)
                    index -= 1
                }
            }
            let rect = CGRect(x: origin.x + start, y: origin.y - lineHeight + lineHeight * 0.12, width: finish - start, height: lineHeight + ceil(descent - leading))
            result.append((rect, color))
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
