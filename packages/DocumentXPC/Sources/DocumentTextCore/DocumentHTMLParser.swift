import Foundation
import DocumentRecords

public enum DocumentHTMLParser {
    private static let maximumNesting = 64
    private static let maximumTagCount = 8_000
    private static let breaking: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "caption", "center", "dd", "details", "dialog", "dir", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li",
        "main", "menu", "nav", "ol", "p", "pre", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]
    private static let hidden: Set<String> = ["script", "style", "iframe", "object", "embed", "noscript", "template", "svg", "canvas", "video", "audio", "head", "title"]
    private static let dropped: Set<String> = ["img", "image", "source", "track", "link", "meta", "base", "input", "frame", "frameset", "applet", "param", "area", "map", "picture", "portal"]
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
    ]
    private static let headTags: Set<String> = ["base", "basefont", "bgsound", "head", "link", "meta", "noscript", "script", "style", "template", "title"]
    private static let ending: Set<String> = ["li", "dt", "dd", "td", "th", "tr", "thead", "tbody", "tfoot", "option", "optgroup", "caption"]
    private static let looks: [String: Look] = [
        "b": Look(bold: true), "strong": Look(bold: true), "i": Look(italic: true), "em": Look(italic: true), "cite": Look(italic: true), "var": Look(italic: true),
        "u": Look(underline: true), "ins": Look(underline: true), "s": Look(strikethrough: true), "strike": Look(strikethrough: true), "del": Look(strikethrough: true),
        "pre": Look(pre: true), "table": Look(bold: false, italic: false, pre: false), "select": Look(bold: false, italic: false), "button": Look(bold: false, italic: false),
    ]
    private static let formatting: Set<String> = ["a", "b", "big", "code", "em", "font", "i", "nobr", "s", "small", "strike", "strong", "tt", "u"]
    private static let cells: Set<String> = ["td", "th", "caption"]
    private static let scopes = cells.union(["table", "button", "select"])
    private static let special = breaking.union(scopes).union(["html", "body"])
    private static let grids: Set<String> = ["table", "thead", "tbody", "tfoot", "tr"]
    private static let implied: Set<String> = ["dd", "dt", "li", "option", "p"]
    private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
    private static let kinds: [String: Kind] = {
        var result = looks.mapValues { Kind(look: $0) }
        for (names, trait) in [(breaking, Traits.breaking), (hidden, .hidden), (dropped, .dropped), (voidTags, .void), (ending, .ending), (formatting, .formatting), (cells, .cell), (scopes, .scope), (special, .special), (grids, .grid), (tableParts, .part), (headings, .heading), (containers, .container)] {
            for name in names { result[name, default: Kind()].traits.insert(trait) }
        }
        return result
    }()
    private static let rowParts: Set<String> = ["td", "th", "tr", "caption"]
    private static let tableParts: Set<String> = ["td", "th", "tr", "thead", "tbody", "tfoot", "caption"]
    private static let containers = grids.union(["ul", "ol", "menu", "dir"])
    private static let weights = ["normal": 400, "lighter": 400, "bold": 700, "bolder": 700]
    private static let slants = ["normal": false, "italic": true, "oblique": true]
    private static let widths: Set<String> = [
        "normal", "small-caps", "ultra-condensed", "extra-condensed", "condensed", "semi-condensed", "semi-expanded", "expanded", "extra-expanded", "ultra-expanded",
    ]
    private static let sizes: Set<String> = ["xx-small", "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large", "smaller", "larger"]
    private static let units: Set<String> = ["", "%", "px", "pt", "pc", "em", "rem", "ex", "ch", "in", "cm", "mm", "q", "vw", "vh", "vmin", "vmax"]
    private static let plainFonts: Set<String> = ["initial", "caption", "icon", "menu", "message-box", "small-caption", "status-bar"]
    private static let whiteSpaces = [
        "pre": true, "pre-wrap": true, "pre-line": true, "preserve": true, "preserve nowrap": true, "preserve-breaks": true,
        "normal": false, "nowrap": false, "initial": false, "collapse": false, "break-spaces": false,
    ]
    private static let displays: Set<String> = [
        "none", "block", "inline", "inline-block", "flow", "flow-root", "contents", "list-item", "flex", "inline-flex", "grid", "inline-grid", "grid-lanes", "inline-grid-lanes",
        "table", "inline-table", "table-row", "table-cell", "table-caption", "table-row-group", "table-header-group", "table-footer-group",
        "-webkit-box", "-webkit-inline-box", "-webkit-flex", "-webkit-inline-flex", "initial", "inherit", "unset", "revert", "revert-layer",
    ]
    private static let innerDisplays: Set<String> = ["flow", "flow-root", "flex", "grid", "grid-lanes", "table"]
    private static let commentStart = Array("<!--".utf8)
    private static let doubleDash = Array("--".utf8)
    private static let dashClose = Array("->".utf8)
    private static let bangClose = Array("!>".utf8)
    private static let hrefBytes = Array("href".utf8)
    private static let styleBytes = Array("style".utf8)
    private static let copiedLineBreak = Array("Apple-interchange-newline".utf8)
    private static let properties: Set<String> = [
        "display", "font", "font-weight", "font-style", "text-decoration", "text-decoration-line", "white-space", "white-space-collapse",
    ]
    private static let hiddenBytes = Array("hidden".utf8)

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
        let rawValue: UInt16
        static let breaking = Traits(rawValue: 1)
        static let hidden = Traits(rawValue: 2)
        static let dropped = Traits(rawValue: 4)
        static let void = Traits(rawValue: 8)
        static let ending = Traits(rawValue: 16)
        static let formatting = Traits(rawValue: 64)
        static let cell = Traits(rawValue: 128)
        static let scope = Traits(rawValue: 256)
        static let special = Traits(rawValue: 512)
        static let grid = Traits(rawValue: 1024)
        static let part = Traits(rawValue: 2048)
        static let heading = Traits(rawValue: 4096)
        static let container = Traits(rawValue: 8192)
    }

    private struct Style: Equatable {
        var bold = false
        var italic = false
        var underline: Int?
        var strikethrough: Int?
        var link: String?
        var pre = false
        var isHidden = false
    }

    private struct Frame {
        var tag: Tag
        var style = Style()
        var hasCell = false
        var start = 0
        var unfinished: [Tag] = []
    }

    private struct Look: Equatable {
        var bold: Bool?
        var italic: Bool?
        var underline: Bool?
        var strikethrough: Bool?
        var pre: Bool?
    }

    private struct Kind {
        var traits: Traits = []
        var look = Look()
    }

    private struct Declaration {
        let property: String
        let values: [String]
    }

    private struct Tag: Equatable {
        let name: String
        let traits: Traits
        let closing: Bool
        var end: Int
        var look = Look()
        var link: String??
        var isHidden = false

        static func == (left: Tag, right: Tag) -> Bool {
            left.name == right.name && left.look == right.look && left.link == right.link && left.isHidden == right.isHidden
        }
    }

    private static func parse(_ html: String, sanitized: Bool) -> DocumentAttributedText? {
        var bytes = Array(html.utf8)
        if var end = bytes.firstIndex(of: 0x0D) {
            var lines: [UInt8] = []
            lines.reserveCapacity(bytes.count)
            var start = 0
            while end < bytes.count {
                lines += bytes[start ..< end]
                lines.append(0x0A)
                start = end + 1 < bytes.count && bytes[end + 1] == 0x0A ? end + 2 : end + 1
                end = bytes[start...].firstIndex(of: 0x0D) ?? bytes.count
            }
            bytes = lines + bytes[start...]
        }
        let textLimit = sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits
        let runLimit = sanitized ? DocumentTextPolicy.maximumRuns : DocumentLimits.maximumRuns
        var index = 0
        var tags = 0
        var skip: String?
        var style = Style()
        var stack: [Frame] = []
        var unfinished: [Tag] = []
        var text: [UInt8] = []
        text.reserveCapacity(min(bytes.count, textLimit))
        var utf16 = 0
        var runs: [DocumentTextRun] = []
        var runStart = 0
        var space: Style?
        var wrote = false
        var closer = true
        var softEnd = -1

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
            guard !style.isHidden else { return true }
            var run = run
            if style.pre, run.first == UInt8(ascii: "\n") {
                if space == nil, softEnd == text.count { run = run.dropFirst() }
                space = nil
                softEnd = -1
            }
            if let spaced = space {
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
            guard !style.isHidden else { return }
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
                softEnd = text.count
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

        func readAttributes(_ tag: inout Tag) -> Bool {
            var css: String?
            var isHidden: Bool?
            var isShort = true
            var cursor = tag.end
            func take(_ isPart: (UInt8) -> Bool) -> ArraySlice<UInt8> {
                let start = cursor
                while cursor < bytes.count, isPart(bytes[cursor]) { cursor += 1 }
                return bytes[start ..< cursor]
            }
            func isKey(_ key: ArraySlice<UInt8>, _ name: [UInt8]) -> Bool {
                key.count == name.count && zip(key, name).allSatisfy { lower($0) == $1 }
            }
            while true {
                _ = take { isSpace($0) || $0 == UInt8(ascii: "/") }
                guard cursor < bytes.count else { return false }
                if bytes[cursor] == UInt8(ascii: ">") { break }
                let start = cursor
                cursor += 1
                _ = take { !isSpace($0) && $0 != UInt8(ascii: "/") && $0 != UInt8(ascii: ">") && $0 != UInt8(ascii: "=") }
                let key = bytes[start ..< cursor]
                isShort = isShort && key.count <= 64
                _ = take(isSpace)
                var value = bytes[cursor ..< cursor]
                if cursor < bytes.count, bytes[cursor] == UInt8(ascii: "=") {
                    cursor += 1
                    _ = take(isSpace)
                    guard cursor < bytes.count else { return false }
                    let quote = bytes[cursor]
                    if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                        guard let end = findByte(quote, from: cursor + 1) else { return false }
                        value = bytes[cursor + 1 ..< end]
                        cursor = end + 1
                    } else {
                        value = take { !isSpace($0) && $0 != UInt8(ascii: ">") }
                    }
                    isShort = isShort && (value.count <= 8192 || value.lazy.filter { $0 & 0xC0 != 0x80 }.count <= 8192)
                }
                guard isShort else { continue }
                if tag.link == nil, tag.name == "a", isKey(key, hrefBytes) {
                    let href = decode(value)
                    tag.link = .some(sanitized ? DocumentTextPolicy.safeLink(href) : href.utf8.count <= 8192 ? href : nil)
                } else if css == nil, isKey(key, styleBytes) {
                    css = decode(value)
                } else if isHidden == nil, isKey(key, hiddenBytes) {
                    isHidden = decode(value).lowercased() != "until-found"
                }
            }
            tag.end = cursor + 1
            let styles = css.map(declarations) ?? []
            if !styles.isEmpty { restyle(&tag.look, styles) }
            tag.isHidden = styles.last { $0.property == "display" && isDisplay($0.values) }.map { $0.values == ["none"] } ?? isHidden ?? false
            return true
        }

        func tag(at position: Int) -> Tag? {
            guard closer, position < bytes.count, bytes[position] == UInt8(ascii: "<") else { return nil }
            let closing = position + 1 < bytes.count && bytes[position + 1] == UInt8(ascii: "/")
            guard let parsed = name(at: position + (closing ? 2 : 1)) else { return nil }
            let kind = kinds[parsed.name] ?? Kind()
            var tag = Tag(name: parsed.name, traits: kind.traits, closing: closing, end: parsed.end, look: kind.look)
            closer = readAttributes(&tag)
            return closer ? tag : nil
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

        func isDisplay(_ values: [String]) -> Bool {
            if values.contains(where: { $0.contains("var(--") || $0.contains("env(") }) { return true }
            if values.count == 2, let inner = values.first(where: { $0 != "block" && $0 != "inline" }) { return innerDisplays.contains(inner) && values.contains { $0 == "block" || $0 == "inline" } }
            return values.count == 1 && displays.contains(values[0])
        }

        func declarations(_ css: String) -> [Declaration] {
            let source = Array(css.utf8)
            var normal: [Declaration] = []
            var important: [Declaration] = []
            var text: [UInt8] = []
            var closers: [UInt8] = []
            var colon: Int?
            var bang: Int?
            var cursor = 0
            func words(_ part: ArraySlice<UInt8>) -> [String] { part.split(whereSeparator: isSpace).map { String(decoding: $0, as: UTF8.self) } }
            func finish() {
                if let colon, case let name = words(text[..<colon]), name.count == 1, properties.contains(name[0]) {
                    let result = Declaration(property: name[0], values: words(text[(colon + 1) ..< (bang ?? text.count)]))
                    if let bang { if words(text[(bang + 1)...]) == ["important"] { important.append(result) } } else { normal.append(result) }
                }
                text.removeAll(keepingCapacity: true)
                colon = nil
                bang = nil
            }
            while cursor < source.count {
                let byte = source[cursor]
                cursor += 1
                let closer = closers.last
                if byte == UInt8(ascii: "\\") {
                    let digits = source[cursor...].prefix(6).prefix { ($0 | 0x20) &- 0x61 < 6 || $0 &- 0x30 < 10 }
                    let code = digits.isEmpty ? source[cursor...].first.map(UInt32.init) : UInt32(String(decoding: digits, as: UTF8.self), radix: 16)
                    cursor = min(source.count, cursor + max(1, digits.count))
                    if !digits.isEmpty, cursor < source.count, isSpace(source[cursor]) { cursor += 1 }
                    text.append(code.flatMap { $0 < 0x80 && isName(UInt8($0)) ? lower(UInt8($0)) : nil } ?? 0x7F)
                    continue
                }
                if closer == UInt8(ascii: "\"") || closer == UInt8(ascii: "'") || closer == 0 {
                    if byte == (closer == 0 ? UInt8(ascii: ")") : closer) || byte == UInt8(ascii: "\n") && closer != 0 { closers.removeLast() }
                } else if byte == UInt8(ascii: "/"), cursor < source.count, source[cursor] == UInt8(ascii: "*") {
                    cursor += 2
                    while cursor < source.count, source[cursor] != UInt8(ascii: "/") || source[cursor - 1] != UInt8(ascii: "*") { cursor += 1 }
                    cursor += 1
                    text.append(UInt8(ascii: " "))
                    continue
                } else if byte == closer {
                    closers.removeLast()
                } else {
                    switch byte {
                    case UInt8(ascii: "\""), UInt8(ascii: "'"): closers.append(byte)
                    case UInt8(ascii: "("):
                        let first = source[cursor...].first { !isSpace($0) }
                        let isPlainURL = text.suffix(3).elementsEqual("url".utf8) && first != UInt8(ascii: "\"") && first != UInt8(ascii: "'")
                        closers.append(isPlainURL ? 0 : UInt8(ascii: ")"))
                    case UInt8(ascii: "["), UInt8(ascii: "{"): closers.append(byte + 2)
                    case 0xC2 where cursor < source.count && source[cursor] == 0xA0:
                        cursor += 1
                        text.append(UInt8(ascii: " "))
                        continue
                    case UInt8(ascii: ";") where closer == nil:
                        finish()
                        continue
                    case UInt8(ascii: ":") where closer == nil && colon == nil: colon = text.count
                    case UInt8(ascii: "!") where closer == nil && bang == nil: bang = text.count
                    default: break
                    }
                }
                text.append(lower(byte))
            }
            finish()
            return normal + important
        }

        func font(_ values: [String]) -> (bold: Bool?, italic: Bool?)? {
            if values.count == 1 {
                if values[0] == "inherit" || values[0] == "unset" { return (nil, nil) }
                return plainFonts.contains(values[0]) ? (false, false) : nil
            }
            let words = values.prefix { weights[$0] != nil || slants[$0] != nil || widths.contains($0) || (1 ... 1000).contains(Int($0) ?? 0) }
            let special = words.filter { $0 != "normal" }
            let heavy = special.compactMap { weights[$0] ?? Int($0) }
            let slanted = special.filter { slants[$0] != nil }
            guard words.count <= 4, heavy.count <= 1, slanted.count <= 1 else { return nil }
            let tail = values.dropFirst(words.count).joined(separator: " ")
            let size = tail.prefix { $0 != " " && $0 != "/" }
            let unit = size.drop { $0.isNumber || $0 == "." }
            guard sizes.contains(String(size)) || unit.count < size.count && units.contains(String(unit)) else { return nil }
            var family = tail.dropFirst(size.count).drop { $0 == " " }
            if family.first == "/" { family = family.dropFirst().drop { $0 == " " }.drop { $0 != " " }.dropFirst() }
            guard let first = family.first, !first.isNumber, !family.contains("var(") else { return nil }
            return (heavy.contains { $0 >= 600 }, !slanted.isEmpty)
        }

        func restyle(_ look: inout Look, _ styles: [Declaration]) {
            for declaration in styles {
                let values = declaration.values
                switch declaration.property {
                case "font":
                    if let font = font(values) { (look.bold, look.italic) = font }
                case "font-weight":
                    if let weight = values.first.flatMap({ weights[$0] ?? Int($0) }) { look.bold = weight >= 600 }
                case "font-style":
                    if let slant = values.first.flatMap({ slants[$0] }) { look.italic = slant }
                case "white-space", "white-space-collapse":
                    let value = values.joined(separator: " ")
                    look.pre = value == "inherit" || value == "unset" ? nil : whiteSpaces[value] ?? look.pre
                case "text-decoration", "text-decoration-line":
                    look.underline = values.contains("underline") ? true : nil
                    look.strikethrough = values.contains("line-through") ? true : nil
                default: break
                }
            }
        }

        func enter(_ entered: Frame) -> Bool {
            var frame = entered
            let tag = frame.tag
            frame.style = style
            stack.append(frame)
            if tag.isHidden { style.isHidden = true }
            let look = tag.look
            if let bold = look.bold { style.bold = bold }
            if let italic = look.italic { style.italic = italic }
            if let pre = look.pre { style.pre = pre }
            if look.underline == true { style.underline = 1 }
            if look.strikethrough == true { style.strikethrough = 1 }
            if let link = tag.link { style.link = link }
            return style == frame.style || emit(frame.style)
        }

        func open(_ tag: Tag) -> Bool {
            var frame = Frame(tag: tag, start: text.count)
            if tag.traits.contains(.cell) { swap(&frame.unfinished, &unfinished) }
            return enter(frame)
        }

        let unnamed = Tag(name: "", traits: [], closing: false, end: 0)

        func leaveGrid() -> Bool {
            guard let last = stack.last, last.tag.traits.contains(.grid), let table = stack.last(where: { $0.tag.name == "table" }) else { return true }
            guard emit(), enter(Frame(tag: unnamed)) else { return false }
            style = table.style
            return true
        }

        func reopen() -> Bool {
            for tag in unfinished where stack.count < maximumNesting {
                guard enter(Frame(tag: tag)) else { return false }
            }
            unfinished = []
            return true
        }

        func unwind(to match: Int, adopting: Bool = false) -> Bool {
            let closed = stack[match]
            if closed.tag.traits.contains(.breaking), !(match + 1 < stack.count ? stack[match + 1].style : style).isHidden {
                let isEmpty = (style.pre || closed.tag.name == "pre") && closed.start == text.count
                wrote = wrote || isEmpty
                guard newline(always: isEmpty) else { return false }
            }
            let inner = style
            var kept: [Frame] = []
            if closed.tag.traits.contains(.cell) {
                unfinished = closed.unfinished
            } else if match + 1 < stack.count {
                let block = adopting ? stack[(match + 1)...].lastIndex { $0.tag.traits.contains(.special) } : nil
                if let block { kept = stack[(match + 1) ... block].filter { !$0.tag.traits.isDisjoint(with: [.special, .formatting]) } }
                let rest = stack[((block ?? match) + 1)...]
                let open = rest.prefix { !$0.tag.traits.contains(.cell) }.map(\.tag).filter { $0.traits.contains(.formatting) }
                if let cell = rest.first(where: { $0.tag.traits.contains(.cell) }) { unfinished = cell.unfinished }
                if !open.isEmpty {
                    unfinished = Array((open + unfinished).suffix(maximumNesting / 4))
                    for tag in open where unfinished.filter({ $0 == tag }).count > 3 { unfinished.remove(at: unfinished.firstIndex(of: tag)!) }
                }
            }
            stack.removeLast(stack.count - match)
            style = closed.style
            guard kept.isEmpty else { return emit(inner) && kept.allSatisfy(enter) }
            while stack.last?.tag.name.isEmpty == true { style = stack.removeLast().style }
            return style == inner || emit(inner)
        }

        func find(_ closes: (String) -> Bool, before stops: (Tag) -> Bool) -> Int? {
            for index in stack.indices.reversed() {
                if closes(stack[index].tag.name) { return index }
                if stops(stack[index].tag) { return nil }
            }
            return nil
        }

        func close(_ tag: Tag) -> Bool {
            let name = tag.name
            if name == "body" || name == "html" { return true }
            if tag.traits.contains(.formatting) {
                if let index = unfinished.lastIndex(where: { $0.name == name }) {
                    unfinished.remove(at: index)
                    return true
                }
                return find({ $0 == name }, before: { $0.traits.contains(.scope) }).map { unwind(to: $0, adopting: true) } ?? true
            }
            if name == "tbody" { return closeOpen({ $0 == "tr" || $0 == name }, before: { $0.name == "table" }) }
            let isHeading = tag.traits.contains(.heading), isTable = name == "table" || tag.traits.contains(.part), isBlock = tag.traits.contains(.special)
            let match = find({ $0 == name || isHeading && headings.contains($0) }) { open in
                isTable ? open.name == "table" : open.traits.contains(isBlock ? .scope : .special) || name == "li" && (open.name == "ul" || open.name == "ol")
            }
            if let match { return unwind(to: match) }
            return style.isHidden || isTable || !tag.traits.contains(.breaking) || newline()
        }

        func closeOpen(_ closes: (String) -> Bool, before stops: (Tag) -> Bool) -> Bool {
            while let match = find(closes, before: stops) {
                guard unwind(to: match) else { return false }
            }
            return true
        }

        func closeCells(_ closes: (String) -> Bool) -> Bool {
            guard closeOpen(closes, before: { $0.name == "table" }) else { return false }
            guard let grid = stack.lastIndex(where: { $0.tag.traits.contains(.grid) }), grid + 1 < stack.count else { return true }
            return unwind(to: grid + 1)
        }

        func prepare(_ tag: Tag) -> Bool {
            let name = tag.name
            let isInSelect = (name == "option" || name == "optgroup" || name == "hr") && find({ $0 == "select" }, before: { $0.traits.contains(.scope) }) != nil
            func isOther(_ open: Tag) -> Bool { open.traits.contains(.special) && open.name != "address" && open.name != "div" && open.name != "p" }
            if tag.traits.contains(.breaking), name != "table" {
                guard closeOpen({ $0 == "p" }, before: { $0.traits.contains(.scope) }) else { return false }
                if tag.traits.contains(.heading) { return closeOpen(headings.contains) { _ in true } }
            }
            if name == "a" || name == "nobr" {
                unfinished.removeAll { $0.name == name }
                if let match = find({ $0 == name }, before: { $0.traits.contains(.scope) }) { return unwind(to: match, adopting: true) }
                if let match = find({ $0 == name }, before: { $0.traits.contains(.cell) }) { stack[match].tag = unnamed }
            }
            if name == "hr", isInSelect { return closeOpen({ $0 == "optgroup" || implied.contains($0) }) { _ in true } }
            if name == "table" { return closeOpen({ $0 == name }, before: { $0.traits.contains(.cell) }) }
            if name == "button" { return closeOpen({ $0 == name }, before: { $0.traits.contains(.scope) }) }
            guard tag.traits.contains(.ending) else { return true }
            switch name {
            case "li": return closeOpen({ $0 == "li" }, before: isOther)
            case "dt", "dd": return closeOpen({ $0 == "dt" || $0 == "dd" }, before: isOther)
            case "td", "th":
                guard closeCells(cells.contains) else { return false }
                if let grid = stack.last, grid.tag.traits.contains(.grid), grid.tag.name != "tr" {
                    guard open(Tag(name: "tr", traits: [.breaking, .ending, .special, .grid, .part, .container], closing: false, end: 0)) else { return false }
                }
                guard !style.isHidden, !tag.isHidden else { return true }
                guard let row = stack.lastIndex(where: { $0.tag.name == "tr" || $0.tag.name == "table" }) else { return true }
                space = nil
                if stack[row].hasCell {
                    text.append(UInt8(ascii: "\t"))
                    utf16 += 1
                    wrote = true
                }
                stack[row].hasCell = true
                return utf16 <= textLimit
            case "tr": return closeCells(rowParts.contains)
            case "thead", "tbody", "tfoot", "caption": return closeCells(tableParts.contains)
            case "option": return closeOpen({ $0 == "option" || isInSelect && implied.contains($0) }) { _ in true }
            case "optgroup": return closeOpen({ $0 == "option" || $0 == "optgroup" || isInSelect && implied.contains($0) }) { _ in true }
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
                        guard leaveGrid(), reopen() else { return nil }
                        if parsed.isHidden || style.isHidden { continue }
                        let endsCopy = markup.contains { starts(copiedLineBreak, at: $0) }
                        wrote = wrote || style.pre && !endsCopy
                        guard newline(always: !endsCopy) else { return nil }
                        continue
                    }
                    if parsed.closing {
                        if parsed.traits.contains(.void) { continue }
                        guard close(parsed) else { return nil }
                        continue
                    }
                    if parsed.traits.contains(.part), !stack.contains(where: { $0.tag.name == "table" }) { continue }
                    if parsed.name == "select", let match = find({ $0 == "select" }, before: { $0.traits.contains(.scope) }) {
                        guard unwind(to: match) else { return nil }
                        continue
                    }
                    guard prepare(parsed) else { return nil }
                    if parsed.name != "table", !parsed.traits.contains(.part) {
                        guard leaveGrid() else { return nil }
                    }
                    if !parsed.traits.contains(.special) || parsed.name == "button" || parsed.name == "select" {
                        guard reopen() else { return nil }
                    }
                    if parsed.traits.contains(.breaking), !parsed.isHidden, !style.isHidden {
                        guard newline() else { return nil }
                    }
                    if !parsed.traits.contains(.void) {
                        guard stack.count < maximumNesting else { return nil }
                        guard open(parsed) else { return nil }
                        if parsed.name == "pre", index < bytes.count {
                            if bytes[index] == UInt8(ascii: "\n") {
                                index += 1
                            } else if bytes[index] == UInt8(ascii: "&"), let value = DocumentHTMLReference.decode(bytes, at: index, inAttribute: false), value.value == "\n" {
                                index = value.end
                            }
                        }
                    }
                    continue
                }
            }
            var isPre = style.pre && stack.last?.tag.traits.contains(.container) != true
            if !isSpace(byte), let last = stack.last, last.tag.traits.contains(.grid) {
                guard leaveGrid() else { return nil }
                isPre = style.pre
            }
            if !unfinished.isEmpty, isPre || !isSpace(byte) {
                guard reopen() else { return nil }
                isPre = style.pre
            }
            if byte == UInt8(ascii: "&"), let value = DocumentHTMLReference.decode(bytes, at: index, inAttribute: false) {
                index = value.end
                if !isPre, value.value.isASCII, isSpace(UInt8(value.value.value)) {
                    appendSpace()
                } else {
                    guard append(Array(String(value.value).utf8)[...]) else { return nil }
                }
                continue
            }
            if !isPre, isSpace(byte) {
                appendSpace()
                index += 1
                continue
            }
            let end = textEnd(from: index + 1)
            guard append(bytes[index ..< end]) else { return nil }
            index = end
        }
        if text.last == UInt8(ascii: " "), !stack.contains(where: { $0.tag.traits.contains(.breaking) }) {
            text.removeLast()
            utf16 -= 1
            if runStart > utf16 {
                let last = runs.removeLast()
                runStart = last.location
                style = Style(bold: last.bold, italic: last.italic, underline: last.underline, strikethrough: last.strikethrough, link: last.link)
            }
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
