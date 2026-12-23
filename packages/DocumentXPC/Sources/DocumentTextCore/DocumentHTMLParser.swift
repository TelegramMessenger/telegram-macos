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
    private static let named: [String: Unicode.Scalar] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}",
    ]
    private static let whitespace: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r", "\u{0C}"]
    private static let weights = ["normal": 400, "lighter": 400, "bold": 700, "bolder": 700]

    public static func importText(data: Data, sanitized: Bool) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        var bytes = data
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes = bytes.dropFirst(3) }
        guard let html = String(data: bytes, encoding: .utf8) else { return nil }
        return parse(html, sanitized: sanitized)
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
        let scalars = Array(html.unicodeScalars)
        let textLimit = sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits
        let runLimit = sanitized ? DocumentTextPolicy.maximumRuns : DocumentLimits.maximumRuns
        var index = 0
        var depth = 0
        var tags = 0
        var skip: String?
        var style = Style()
        var stack: [Frame] = []
        var text = String.UnicodeScalarView()
        var utf16 = 0
        var runs: [DocumentTextRun] = []
        var runStart = 0
        var space = false
        var wrote = false
        var boundary = true
        var closer = true

        func emit() -> Bool {
            let length = utf16 - runStart
            guard length > 0 else { return true }
            guard runs.count < runLimit else { return false }
            runs.append(DocumentTextRun(location: runStart, length: length, bold: style.bold, italic: style.italic, underline: style.underline, strikethrough: style.strikethrough, link: style.link))
            runStart = utf16
            return true
        }

        func append(_ scalar: Unicode.Scalar) -> Bool {
            if style.pre {
                text.append(scalar)
                utf16 += scalar.value > 0xffff ? 2 : 1
                space = false
                wrote = true
                boundary = false
            } else if whitespace.contains(scalar) {
                space = wrote && !boundary
            } else {
                if space {
                    text.append(" ")
                    utf16 += 1
                }
                space = false
                text.append(scalar)
                utf16 += scalar.value > 0xffff ? 2 : 1
                wrote = true
                boundary = false
            }
            return utf16 <= textLimit
        }

        func newline(explicit: Bool = false) -> Bool {
            space = false
            boundary = true
            if explicit || (wrote && text.last != "\n") {
                text.append("\n")
                utf16 += 1
                wrote = true
            }
            return utf16 <= textLimit
        }

        func starts(_ prefix: String, at position: Int) -> Bool {
            var cursor = position
            for expected in prefix.unicodeScalars {
                guard cursor < scalars.count, scalars[cursor] == expected else { return false }
                cursor += 1
            }
            return true
        }

        func find(_ needle: String, from position: Int) -> Int? {
            var cursor = position
            while cursor < scalars.count {
                if starts(needle, at: cursor) { return cursor }
                cursor += 1
            }
            return nil
        }

        func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar)
        }

        func isName(_ scalar: Unicode.Scalar) -> Bool {
            isLetter(scalar) || ("0" ... "9").contains(scalar) || scalar == "-" || scalar == ":"
        }

        func name(at position: Int) -> (name: String, end: Int)? {
            guard position < scalars.count, isLetter(scalars[position]) else { return nil }
            var cursor = position
            var value = String.UnicodeScalarView()
            while cursor < scalars.count, isName(scalars[cursor]) {
                guard value.count < 64 else { return nil }
                value.append(scalars[cursor])
                cursor += 1
            }
            return (String(value).lowercased(), cursor)
        }

        func entity(at position: Int) -> (value: Unicode.Scalar, end: Int)? {
            decodeEntity(scalars, at: position)
        }

        func decode(_ raw: String) -> String {
            let source = Array(raw.unicodeScalars)
            var result = String.UnicodeScalarView()
            var cursor = 0
            while cursor < source.count {
                if source[cursor] == "&", let value = decodeEntity(source, at: cursor) {
                    result.append(value.value)
                    cursor = value.end
                    continue
                }
                result.append(source[cursor])
                cursor += 1
            }
            return String(result)
        }

        func attribute(_ wanted: String, in body: ArraySlice<Unicode.Scalar>) -> String? {
            var cursor = body.startIndex
            while cursor < body.endIndex {
                while cursor < body.endIndex, whitespace.contains(body[cursor]) { cursor += 1 }
                guard cursor < body.endIndex else { break }
                var key = String.UnicodeScalarView()
                while cursor < body.endIndex, isName(body[cursor]) {
                    guard key.count < 64 else { return nil }
                    key.append(body[cursor])
                    cursor += 1
                }
                if key.isEmpty {
                    cursor += 1
                    continue
                }
                while cursor < body.endIndex, whitespace.contains(body[cursor]) { cursor += 1 }
                var value = String.UnicodeScalarView()
                if cursor < body.endIndex, body[cursor] == "=" {
                    cursor += 1
                    while cursor < body.endIndex, whitespace.contains(body[cursor]) { cursor += 1 }
                    if cursor < body.endIndex, body[cursor] == "\"" || body[cursor] == "'" {
                        let quote = body[cursor]
                        cursor += 1
                        while cursor < body.endIndex, body[cursor] != quote {
                            guard value.count < 8192 else { return nil }
                            value.append(body[cursor])
                            cursor += 1
                        }
                        if cursor < body.endIndex { cursor += 1 }
                    } else {
                        while cursor < body.endIndex, !whitespace.contains(body[cursor]) {
                            guard value.count < 8192 else { return nil }
                            value.append(body[cursor])
                            cursor += 1
                        }
                    }
                }
                if String(key).lowercased() == wanted { return decode(String(value)) }
            }
            return nil
        }

        func tag(at position: Int) -> (name: String, closing: Bool, selfClosing: Bool, href: String?, css: String?, end: Int)? {
            guard closer, position < scalars.count, scalars[position] == "<" else { return nil }
            let closing = position + 1 < scalars.count && scalars[position + 1] == "/"
            guard let parsed = name(at: position + (closing ? 2 : 1)) else { return nil }
            var cursor = parsed.end
            var quoted: Unicode.Scalar?
            while cursor < scalars.count {
                let scalar = scalars[cursor]
                if let quote = quoted {
                    if scalar == quote { quoted = nil }
                    cursor += 1
                    continue
                }
                if scalar == "\"" || scalar == "'" {
                    quoted = scalar
                    cursor += 1
                    continue
                }
                if scalar == ">" {
                    let inner = scalars[parsed.end ..< cursor]
                    let selfClosing = !closing && voidTags.contains(parsed.name)
                    let href = parsed.name == "a" && !closing ? attribute("href", in: inner) : nil
                    return (parsed.name, closing, selfClosing, href, attribute("style", in: inner), cursor + 1)
                }
                cursor += 1
            }
            closer = false
            return nil
        }

        func closing(_ name: String, from position: Int) -> Int {
            var cursor = position
            let needle = Array(("</" + name).unicodeScalars)
            while cursor < scalars.count {
                if cursor + needle.count <= scalars.count {
                    var matched = true
                    for offset in 0 ..< needle.count {
                        let left = scalars[cursor + offset]
                        let right = needle[offset]
                        let folded = ("A" ... "Z").contains(left) ? Unicode.Scalar(left.value + 32)! : left
                        if folded != right { matched = false; break }
                    }
                    if matched, cursor + needle.count < scalars.count {
                        let next = scalars[cursor + needle.count]
                        if next == ">" || whitespace.contains(next) || next == "/" {
                            return find(">", from: cursor).map { $0 + 1 } ?? scalars.count
                        }
                    }
                }
                cursor += 1
            }
            closer = false
            return scalars.count
        }

        func headEnd(from position: Int) -> Int {
            var cursor = position
            while cursor < scalars.count {
                if closer, scalars[cursor] == "<" {
                    if starts("<!--", at: cursor) {
                        cursor = find("-->", from: cursor + 4).map { $0 + 3 } ?? scalars.count
                        continue
                    }
                    if let parsed = tag(at: cursor) {
                        if parsed.closing, parsed.name == "head" { return parsed.end }
                        if !parsed.closing, parsed.name == "body" || parsed.name == "frameset" || !headTags.contains(parsed.name) {
                            return cursor
                        }
                        cursor = parsed.end
                        continue
                    }
                }
                cursor += 1
            }
            return scalars.count
        }

        func restyle(_ css: String) {
            let outer = stack.last?.style ?? Style()
            for declaration in css.lowercased().split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let values = parts[1].split { $0.isWhitespace || $0 == "!" }.map(String.init)
                switch parts[0].trimmingCharacters(in: .whitespacesAndNewlines) {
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

        func apply(_ name: String, href: String?, css: String? = nil, opening: Bool) -> Bool {
            if opening {
                guard emit() else { return false }
                stack.append(Frame(name: name, style: style))
                switch name {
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

        func closeOpen(_ names: Set<String>) -> Bool {
            while let top = stack.last, names.contains(top.name) {
                guard apply(top.name, href: nil, opening: false) else { return false }
            }
            return true
        }

        func prepare(_ name: String) -> Bool {
            if name != "br", name != "hr", name == "p" || breaking.contains(name) {
                guard closeOpen(["p"]) else { return false }
            }
            switch name {
            case "li": return closeOpen(["li"])
            case "dt", "dd": return closeOpen(["dt", "dd"])
            case "td", "th":
                guard closeOpen(["td", "th"]) else { return false }
                guard let row = stack.lastIndex(where: { $0.name == "tr" || $0.name == "table" }) else { return true }
                space = false
                boundary = true
                if stack[row].hasCell {
                    text.append("\t")
                    utf16 += 1
                    wrote = true
                }
                stack[row].hasCell = true
                return utf16 <= textLimit
            case "tr": return closeOpen(["td", "th", "tr"])
            case "thead", "tbody", "tfoot": return closeOpen(["td", "th", "tr", "thead", "tbody", "tfoot"])
            case "option": return closeOpen(["option"])
            case "optgroup": return closeOpen(["option", "optgroup"])
            default: return true
            }
        }

        while index < scalars.count {
            if let name = skip {
                index = name == "head" ? headEnd(from: index) : closing(name, from: index)
                skip = nil
                continue
            }
            let scalar = scalars[index]
            if closer, scalar == "<" {
                if starts("<!--", at: index) {
                    index = find("-->", from: index + 4).map { $0 + 3 } ?? scalars.count
                    continue
                }
                if starts("<?", at: index) {
                    index = find("?>", from: index + 2).map { $0 + 2 } ?? scalars.count
                    continue
                }
                if starts("<![CDATA[", at: index) {
                    index = find("]]>", from: index + 9).map { $0 + 3 } ?? scalars.count
                    continue
                }
                if starts("<!", at: index), index + 2 < scalars.count, isLetter(scalars[index + 2]) {
                    if let end = find(">", from: index + 2) {
                        index = end + 1
                    } else {
                        closer = false
                        index = scalars.count
                    }
                    continue
                }
                if let parsed = tag(at: index) {
                    tags += 1
                    guard tags <= maximumTagCount else { return nil }
                    index = parsed.end
                    if hidden.contains(parsed.name) {
                        if !parsed.closing, !parsed.selfClosing { skip = parsed.name }
                        continue
                    }
                    if dropped.contains(parsed.name) { continue }
                    if parsed.name == "br" {
                        guard newline(explicit: true) else { return nil }
                        continue
                    }
                    if parsed.closing {
                        if voidTags.contains(parsed.name) { continue }
                        if breaking.contains(parsed.name) {
                            guard newline() else { return nil }
                        }
                        guard apply(parsed.name, href: nil, opening: false) else { return nil }
                        continue
                    }
                    guard prepare(parsed.name) else { return nil }
                    if breaking.contains(parsed.name) {
                        guard newline() else { return nil }
                    }
                    if !parsed.selfClosing {
                        depth += 1
                        guard depth <= maximumNesting else { return nil }
                        guard apply(parsed.name, href: parsed.href, css: parsed.css, opening: true) else { return nil }
                    }
                    continue
                }
            }
            if scalar == "&", let value = entity(at: index) {
                guard append(value.value) else { return nil }
                index = value.end
                continue
            }
            guard append(scalar) else { return nil }
            index += 1
        }
        let output = String(text)
        if !output.isEmpty, runStart < utf16 {
            guard runs.count < runLimit else { return nil }
            runs.append(DocumentTextRun(location: runStart, length: utf16 - runStart, bold: style.bold, italic: style.italic, underline: style.underline, strikethrough: style.strikethrough, link: style.link))
        }
        let result = DocumentAttributedText(text: output, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) && (runs.last.map { $0.location + $0.length } ?? 0) == output.utf16.count ? result : nil
    }

    private static func decodeEntity(_ scalars: [Unicode.Scalar], at position: Int) -> (value: Unicode.Scalar, end: Int)? {
        var cursor = position + 1
        var body = String.UnicodeScalarView()
        while cursor < scalars.count, scalars[cursor] != ";", body.count < 32 {
            body.append(scalars[cursor])
            cursor += 1
        }
        guard cursor < scalars.count, scalars[cursor] == ";", !body.isEmpty else { return nil }
        let token = String(body)
        let value: Unicode.Scalar?
        if token.hasPrefix("#x") || token.hasPrefix("#X") {
            value = UInt32(token.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }
        } else if token.hasPrefix("#") {
            value = UInt32(token.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }
        } else {
            value = named[token]
        }
        guard let value, value != "\u{0}" else { return nil }
        return (value, cursor + 1)
    }
}
