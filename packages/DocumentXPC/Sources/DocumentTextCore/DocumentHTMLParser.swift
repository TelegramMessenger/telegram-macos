import Foundation
import DocumentRecords

public enum DocumentHTMLParser {
    private static let maximumNesting = 64
    private static let maximumTagCount = 8_000
    private static let breaking: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "caption", "center", "dd", "details", "dialog", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li",
        "main", "nav", "ol", "p", "pre", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]
    private static let hidden: Set<String> = ["script", "style", "iframe", "object", "embed", "noscript", "template", "svg", "canvas", "video", "audio", "head", "title"]
    private static let dropped: Set<String> = ["img", "image", "source", "track", "link", "meta", "base", "input", "frame", "frameset", "applet", "param", "area", "map", "picture", "portal"]
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
    ]
    private static let headTags: Set<String> = ["base", "basefont", "bgsound", "head", "link", "meta", "noscript", "script", "style", "template", "title"]
    private static let ending: Set<String> = ["li", "dt", "dd", "td", "th", "tr", "thead", "tbody", "tfoot", "option", "optgroup"]
    private static let styling: Set<String> = ["b", "strong", "i", "em", "cite", "var", "u", "ins", "s", "strike", "del", "pre", "a"]
    private static let traits: [String: Traits] = {
        var result: [String: Traits] = [:]
        for (names, trait) in [(breaking, Traits.breaking), (hidden, .hidden), (dropped, .dropped), (voidTags, .void), (ending, .ending), (styling, .styling)] {
            for name in names { result[name, default: []].insert(trait) }
        }
        return result
    }()
    private static let rowParts: Set<String> = ["td", "th", "tr"]
    private static let tableParts: Set<String> = ["td", "th", "tr", "thead", "tbody", "tfoot"]
    private static let weights = ["normal": 400, "lighter": 400, "bold": 700, "bolder": 700]
    private static let commentStart = Array("<!--".utf8)
    private static let doubleDash = Array("--".utf8)
    private static let dashClose = Array("->".utf8)
    private static let bangClose = Array("!>".utf8)
    private static let hrefBytes = Array("href".utf8)
    private static let styleBytes = Array("style".utf8)
    private static let copiedLineBreak = Array("Apple-interchange-newline".utf8)

    public static func importText(data: Data, sanitized: Bool) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        var bytes = data
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes = bytes.dropFirst(3) }
        guard let html = String(data: bytes, encoding: .utf8) else { return nil }
        return parse(html, sanitized: sanitized)
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x09 || byte == 0x0D || byte == 0x0C
    }

    private struct Traits: OptionSet {
        let rawValue: UInt8
        static let breaking = Traits(rawValue: 1)
        static let hidden = Traits(rawValue: 2)
        static let dropped = Traits(rawValue: 4)
        static let void = Traits(rawValue: 8)
        static let ending = Traits(rawValue: 16)
        static let styling = Traits(rawValue: 32)
    }

    private struct Style: Equatable {
        var bold = false
        var italic = false
        var underline: Int?
        var strikethrough: Int?
        var link: String?
        var pre = false
    }

    private struct Frame {
        var name: String
        var style: Style
        var hasCell = false
    }

    private static func parse(_ html: String, sanitized: Bool) -> DocumentAttributedText? {
        let bytes = Array(html.utf8)
        let textLimit = sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits
        let runLimit = sanitized ? DocumentTextPolicy.maximumRuns : DocumentLimits.maximumRuns
        var index = 0
        var depth = 0
        var tags = 0
        var skip: String?
        var style = Style()
        var stack: [Frame] = []
        var text: [UInt8] = []
        text.reserveCapacity(min(bytes.count, textLimit))
        var utf16 = 0
        var runs: [DocumentTextRun] = []
        var runStart = 0
        var space: Style?
        var wrote = false
        var closer = true

        func emit(_ runStyle: Style? = nil) -> Bool {
            let length = utf16 - runStart
            guard length > 0 else { return true }
            guard runs.count < runLimit else { return false }
            let style = runStyle ?? style
            runs.append(DocumentTextRun(location: runStart, length: length, bold: style.bold, italic: style.italic, underline: style.underline, strikethrough: style.strikethrough, link: style.link))
            runStart = utf16
            return true
        }

        func append(_ run: ArraySlice<UInt8>) -> Bool {
            if style.pre {
                space = nil
            } else if let spaced = space {
                text.append(UInt8(ascii: " "))
                utf16 += 1
                space = nil
                guard spaced == style || emit(spaced) else { return false }
            }
            text.append(contentsOf: run)
            for byte in run where byte & 0xC0 != 0x80 { utf16 += byte < 0xF0 ? 1 : 2 }
            wrote = true
            return utf16 <= textLimit
        }

        func appendSpace() {
            guard wrote, text.last != UInt8(ascii: "\n"), text.last != UInt8(ascii: "\t") else {
                space = nil
                return
            }
            if space == nil { space = style }
        }

        func textEnd(from position: Int) -> Int {
            let isPre = style.pre
            func isText(_ position: Int) -> Bool {
                guard position < bytes.count else { return false }
                let byte = bytes[position]
                return byte > 0x3C || byte != UInt8(ascii: "<") && byte != UInt8(ascii: "&") && (isPre || !isSpace(byte))
            }
            var end = position
            while isText(end) || end < bytes.count && bytes[end] == 0x20 && isText(end + 1) { end += 1 }
            return end
        }

        func newline(always: Bool = false) -> Bool {
            space = nil
            guard wrote else { return true }
            if always || text.last != UInt8(ascii: "\n") {
                text.append(UInt8(ascii: "\n"))
                utf16 += 1
                wrote = true
            }
            return utf16 <= textLimit
        }

        func starts(_ prefix: [UInt8], at position: Int) -> Bool {
            position + prefix.count <= bytes.count && prefix.indices.allSatisfy { bytes[position + $0] == prefix[$0] }
        }

        func find(_ needle: [UInt8], from position: Int) -> Int? {
            var cursor = position
            while let start = findByte(needle[0], from: cursor) {
                if starts(needle, at: start) { return start }
                cursor = start + 1
            }
            return nil
        }

        func findByte(_ needle: UInt8, from position: Int) -> Int? {
            position < bytes.count ? bytes[position...].firstIndex(of: needle) : nil
        }

        func lower(_ byte: UInt8) -> UInt8 {
            byte &- 0x41 < 26 ? byte + 0x20 : byte
        }

        func markupEnd(at position: Int) -> Int? {
            guard position + 1 < bytes.count else { return nil }
            if starts(commentStart, at: position) {
                let body = position + 4
                if body < bytes.count, bytes[body] == UInt8(ascii: ">") { return body + 1 }
                if starts(dashClose, at: body) { return body + 2 }
                var cursor = body
                while let dashes = find(doubleDash, from: cursor) {
                    if dashes + 2 < bytes.count, bytes[dashes + 2] == UInt8(ascii: ">") { return dashes + 3 }
                    if starts(bangClose, at: dashes + 2) { return dashes + 4 }
                    cursor = dashes + 1
                }
                return bytes.count
            }
            let closesNothing = bytes[position + 1] == UInt8(ascii: "/") && position + 2 < bytes.count && !isLetter(bytes[position + 2])
            guard bytes[position + 1] == UInt8(ascii: "!") || bytes[position + 1] == UInt8(ascii: "?") || closesNothing else { return nil }
            return findByte(UInt8(ascii: ">"), from: position + 2).map { $0 + 1 } ?? bytes.count
        }

        func isLetter(_ byte: UInt8) -> Bool {
            (byte | 0x20) &- 0x61 < 26
        }

        func isName(_ byte: UInt8) -> Bool {
            isLetter(byte) || byte &- 0x30 < 10 || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ":")
        }

        func name(at position: Int) -> (name: String, end: Int)? {
            guard position < bytes.count, isLetter(bytes[position]) else { return nil }
            var cursor = position
            var hasCapital = false
            while cursor < bytes.count, isName(bytes[cursor]) {
                guard cursor < position + 64 else { return nil }
                hasCapital = hasCapital || bytes[cursor] != lower(bytes[cursor])
                cursor += 1
            }
            let name = String(decoding: bytes[position ..< cursor], as: UTF8.self)
            return (hasCapital ? name.lowercased() : name, cursor)
        }

        func decode(_ raw: ArraySlice<UInt8>) -> String {
            guard raw.contains(UInt8(ascii: "&")) else { return String(decoding: raw, as: UTF8.self) }
            let source = Array(raw)
            var result: [UInt8] = []
            result.reserveCapacity(source.count)
            var cursor = 0
            while cursor < source.count {
                if source[cursor] == UInt8(ascii: "&"), let value = DocumentHTMLReference.decode(source, at: cursor, inAttribute: true) {
                    result.append(contentsOf: String(value.value).utf8)
                    cursor = value.end
                    continue
                }
                result.append(source[cursor])
                cursor += 1
            }
            return String(decoding: result, as: UTF8.self)
        }

        func attributes(in body: ArraySlice<UInt8>, wantHref: Bool) -> (href: String?, css: String?) {
            var href: String?
            var css: String?
            var cursor = body.startIndex
            while cursor < body.endIndex {
                while cursor < body.endIndex, isSpace(body[cursor]) { cursor += 1 }
                guard cursor < body.endIndex else { break }
                var keyCount = 0
                var isHref = wantHref && href == nil
                var isStyle = css == nil
                while cursor < body.endIndex, isName(body[cursor]) {
                    guard keyCount < 64 else { return (href, css) }
                    let folded = lower(body[cursor])
                    if isHref, keyCount >= 4 || folded != hrefBytes[keyCount] {
                        isHref = false
                    }
                    if isStyle, keyCount >= 5 || folded != styleBytes[keyCount] {
                        isStyle = false
                    }
                    keyCount += 1
                    cursor += 1
                }
                if keyCount == 0 {
                    cursor += 1
                    continue
                }
                isHref = isHref && keyCount == 4
                isStyle = isStyle && keyCount == 5
                while cursor < body.endIndex, isSpace(body[cursor]) { cursor += 1 }
                var value = body[cursor ..< cursor]
                if cursor < body.endIndex, body[cursor] == UInt8(ascii: "=") {
                    cursor += 1
                    while cursor < body.endIndex, isSpace(body[cursor]) { cursor += 1 }
                    if cursor < body.endIndex, body[cursor] == UInt8(ascii: "\"") || body[cursor] == UInt8(ascii: "'") {
                        let quote = body[cursor]
                        cursor += 1
                        value = body[cursor...].prefix { $0 != quote }
                        cursor = min(value.endIndex + 1, body.endIndex)
                    } else {
                        value = body[cursor...].prefix { !isSpace($0) }
                        cursor = value.endIndex
                    }
                    guard value.count <= 8192 || value.lazy.filter({ $0 & 0xC0 != 0x80 }).count <= 8192 else { return (href, css) }
                }
                if isHref {
                    href = decode(value)
                    if css != nil { return (href, css) }
                } else if isStyle {
                    css = decode(value)
                    if !wantHref || href != nil { return (href, css) }
                }
            }
            return (href, css)
        }

        func tag(at position: Int) -> (name: String, traits: Traits, closing: Bool, href: String?, css: String?, end: Int)? {
            guard closer, position < bytes.count, bytes[position] == UInt8(ascii: "<") else { return nil }
            let closing = position + 1 < bytes.count && bytes[position + 1] == UInt8(ascii: "/")
            guard let parsed = name(at: position + (closing ? 2 : 1)) else { return nil }
            var cursor = parsed.end
            var quoted: UInt8?
            while cursor < bytes.count {
                let byte = bytes[cursor]
                if let quote = quoted {
                    if byte == quote { quoted = nil }
                    cursor += 1
                    continue
                }
                if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                    quoted = byte
                    cursor += 1
                    continue
                }
                if byte == UInt8(ascii: ">") {
                    if closing {
                        return (parsed.name, traits[parsed.name] ?? [], true, nil, nil, cursor + 1)
                    }
                    let inner = bytes[parsed.end ..< cursor]
                    let parsedAttrs = attributes(in: inner, wantHref: parsed.name == "a")
                    return (parsed.name, traits[parsed.name] ?? [], false, parsedAttrs.href, parsedAttrs.css, cursor + 1)
                }
                cursor += 1
            }
            closer = false
            return nil
        }

        func closing(_ name: String, from position: Int) -> Int {
            var cursor = position
            let closeLength = 2 + name.utf8.count
            while cursor + closeLength < bytes.count {
                if bytes[cursor] == UInt8(ascii: "<"), bytes[cursor + 1] == UInt8(ascii: "/") {
                    var matchCursor = cursor + 2
                    var matched = true
                    for expected in name.utf8 {
                        if lower(bytes[matchCursor]) != expected {
                            matched = false
                            break
                        }
                        matchCursor += 1
                    }
                    if matched {
                        let next = bytes[cursor + closeLength]
                        if next == UInt8(ascii: ">") || isSpace(next) || next == UInt8(ascii: "/") {
                            return findByte(UInt8(ascii: ">"), from: cursor + closeLength).map { $0 + 1 } ?? bytes.count
                        }
                    }
                }
                cursor += 1
            }
            closer = false
            return bytes.count
        }

        func headEnd(from position: Int) -> Int {
            var cursor = position
            while cursor < bytes.count {
                if closer, bytes[cursor] == UInt8(ascii: "<") {
                    if let end = markupEnd(at: cursor) {
                        cursor = end
                        continue
                    }
                    if let parsed = tag(at: cursor) {
                        if parsed.closing, parsed.name == "head" { return parsed.end }
                        if !parsed.closing, parsed.name == "body" || parsed.name == "frameset" || !headTags.contains(parsed.name) {
                            return cursor
                        }
                        cursor = !parsed.closing && parsed.name != "head" && hidden.contains(parsed.name) ? closing(parsed.name, from: parsed.end) : parsed.end
                        continue
                    }
                }
                cursor += 1
            }
            return bytes.count
        }

        func property(_ name: Substring) -> String {
            let name = name.drop { $0 == " " }
            let isPlain = name.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7f }
            return isPlain ? String(name) : name.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func restyle(_ css: String) {
            let outer = stack.last?.style ?? Style()
            for declaration in css.lowercased().split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let values = parts[1].split { $0.isWhitespace || $0 == "!" }.map(String.init)
                switch property(parts[0]) {
                case "font-weight":
                    if let weight = values.first.flatMap({ weights[$0] ?? Int($0) }) { style.bold = weight >= 600 }
                case "font-style":
                    if let value = values.first, ["normal", "italic", "oblique"].contains(value) { style.italic = value != "normal" }
                case "text-decoration", "text-decoration-line":
                    style.underline = values.contains("underline") ? 1 : outer.underline
                    style.strikethrough = values.contains("line-through") ? 1 : outer.strikethrough
                default: break
                }
            }
        }

        func apply(_ name: String, _ traits: Traits = [], href: String?, css: String? = nil, opening: Bool) -> Bool {
            if opening {
                guard emit() else { return false }
                stack.append(Frame(name: name, style: style))
                switch name {
                case _ where !traits.contains(.styling): break
                case "b", "strong": style.bold = true
                case "i", "em", "cite", "var": style.italic = true
                case "u", "ins": style.underline = 1
                case "s", "strike", "del": style.strikethrough = 1
                case "pre": style.pre = true
                case "a":
                    if let href {
                        style.link = sanitized ? DocumentTextPolicy.safeLink(href) : (href.utf8.count <= 8192 ? href : nil)
                    }
                default: break
                }
                if let css { restyle(css) }
            } else if let match = stack.lastIndex(where: { $0.name == name }) {
                guard emit() else { return false }
                while stack.count > match {
                    let frame = stack.removeLast()
                    style = frame.style
                    depth = max(0, depth - 1)
                }
            }
            return true
        }

        func closeOpen(_ closes: (String) -> Bool) -> Bool {
            while let top = stack.last, closes(top.name) {
                guard apply(top.name, href: nil, opening: false) else { return false }
            }
            return true
        }

        func prepare(_ name: String, _ traits: Traits) -> Bool {
            if traits.contains(.breaking), name != "br", name != "hr" {
                guard closeOpen({ $0 == "p" }) else { return false }
            }
            guard traits.contains(.ending) else { return true }
            switch name {
            case "li": return closeOpen { $0 == "li" }
            case "dt", "dd": return closeOpen { $0 == "dt" || $0 == "dd" }
            case "td", "th":
                guard closeOpen({ $0 == "td" || $0 == "th" }) else { return false }
                guard let row = stack.lastIndex(where: { $0.name == "tr" || $0.name == "table" }) else { return true }
                space = nil
                if stack[row].hasCell {
                    text.append(UInt8(ascii: "\t"))
                    utf16 += 1
                    wrote = true
                }
                stack[row].hasCell = true
                return utf16 <= textLimit
            case "tr": return closeOpen(rowParts.contains)
            case "thead", "tbody", "tfoot": return closeOpen(tableParts.contains)
            case "option": return closeOpen { $0 == "option" }
            case "optgroup": return closeOpen { $0 == "option" || $0 == "optgroup" }
            default: return true
            }
        }

        while index < bytes.count {
            if let name = skip {
                index = name == "head" ? headEnd(from: index) : closing(name, from: index)
                skip = nil
                continue
            }
            let byte = bytes[index]
            if closer, byte == UInt8(ascii: "<") {
                if let end = markupEnd(at: index) {
                    index = end
                    continue
                }
                if let parsed = tag(at: index) {
                    let markup = index ..< parsed.end
                    tags += 1
                    guard tags <= maximumTagCount else { return nil }
                    index = parsed.end
                    if parsed.traits.contains(.hidden) {
                        if !parsed.closing, !parsed.traits.contains(.void) { skip = parsed.name }
                        continue
                    }
                    if parsed.traits.contains(.dropped) { continue }
                    if parsed.name == "br" {
                        let endsCopy = markup.contains { starts(copiedLineBreak, at: $0) }
                        guard newline(always: !endsCopy) else { return nil }
                        continue
                    }
                    if parsed.closing {
                        if parsed.traits.contains(.void) { continue }
                        if parsed.traits.contains(.breaking) {
                            guard newline() else { return nil }
                        }
                        guard apply(parsed.name, href: nil, opening: false) else { return nil }
                        continue
                    }
                    guard prepare(parsed.name, parsed.traits) else { return nil }
                    if parsed.traits.contains(.breaking) {
                        guard newline() else { return nil }
                    }
                    if !parsed.traits.contains(.void) {
                        depth += 1
                        guard depth <= maximumNesting else { return nil }
                        guard apply(parsed.name, parsed.traits, href: parsed.href, css: parsed.css, opening: true) else { return nil }
                    }
                    continue
                }
            }
            if byte == UInt8(ascii: "&"), let value = DocumentHTMLReference.decode(bytes, at: index, inAttribute: false) {
                index = value.end
                if !style.pre, value.value.isASCII, isSpace(UInt8(value.value.value)) {
                    appendSpace()
                } else {
                    guard append(Array(String(value.value).utf8)[...]) else { return nil }
                }
                continue
            }
            if !style.pre, isSpace(byte) {
                appendSpace()
                index += 1
                continue
            }
            let end = textEnd(from: index + 1)
            guard append(bytes[index ..< end]) else { return nil }
            index = end
        }
        let output = String(decoding: text, as: UTF8.self)
        if !output.isEmpty, runStart < utf16 {
            guard runs.count < runLimit else { return nil }
            runs.append(DocumentTextRun(location: runStart, length: utf16 - runStart, bold: style.bold, italic: style.italic, underline: style.underline, strikethrough: style.strikethrough, link: style.link))
        }
        let result = DocumentAttributedText(text: output, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) && (runs.last.map { $0.location + $0.length } ?? 0) == output.utf16.count ? result : nil
    }
}
