import Foundation

public struct TelegramBotEntity: Equatable {
    public var type: String
    public var offset: Int
    public var length: Int
    public var url: String?
    public var language: String?

    public init(_ type: String, offset: Int, length: Int, url: String? = nil, language: String? = nil) {
        self.type = type
        self.offset = offset
        self.length = length
        self.url = url
        self.language = language
    }

    public var end: Int {
        return offset + length
    }

    var json: [String: Any] {
        var object: [String: Any] = ["type": type, "offset": offset, "length": length]
        if let url {
            object["url"] = url
        }
        if let language, !language.isEmpty {
            object["language"] = language
        }
        return object
    }

    var isEmphasis: Bool {
        return ["bold", "italic", "strikethrough", "underline", "spoiler"].contains(type)
    }

    var isCode: Bool {
        return type == "code" || type == "pre"
    }
}

public struct TelegramBotFormatted: Equatable {
    public var text: String
    public var entities: [TelegramBotEntity]

    public init(_ text: String, entities: [TelegramBotEntity] = []) {
        self.text = text
        self.entities = entities
    }

    public var plain: TelegramBotFormatted {
        return TelegramBotFormatted(text)
    }

    public func split(limit: Int = TelegramBotReply.limit) -> [TelegramBotFormatted] {
        var parts: [TelegramBotFormatted] = []
        var rest = trimmed()
        while rest.text.utf16.count > limit {
            let point = TelegramBotFormatted.cutPoint(rest.text, limit: limit)
            let head = rest.slice(0, point.head).trimmed()
            if !head.text.isEmpty {
                parts.append(head)
            }
            rest = rest.slice(point.rest, rest.text.utf16.count).trimmed()
        }
        if !rest.text.isEmpty {
            parts.append(rest)
        }
        return parts
    }

    func slice(_ lower: Int, _ upper: Int) -> TelegramBotFormatted {
        let units = Array(text.utf16)
        let low = max(0, min(lower, units.count))
        let high = max(low, min(upper, units.count))
        let piece = String(decoding: units[low ..< high], as: UTF16.self)
        let kept = entities.compactMap { entity -> TelegramBotEntity? in
            let start = max(entity.offset, low)
            let end = min(entity.end, high)
            guard end > start else {
                return nil
            }
            var copy = entity
            copy.offset = start - low
            copy.length = end - start
            return copy
        }
        return TelegramBotFormatted(piece, entities: kept)
    }

    func trimmed() -> TelegramBotFormatted {
        let blank = CharacterSet.whitespacesAndNewlines
        var lead = 0
        for scalar in text.unicodeScalars {
            guard blank.contains(scalar) else { break }
            lead += scalar.utf16.count
        }
        let count = text.utf16.count
        guard lead < count else {
            return TelegramBotFormatted("")
        }
        var trail = 0
        for scalar in text.unicodeScalars.reversed() {
            guard blank.contains(scalar) else { break }
            trail += scalar.utf16.count
        }
        return lead == 0 && trail == 0 ? self : slice(lead, count - trail)
    }

    static func cutPoint(_ text: String, limit: Int) -> (head: Int, rest: Int) {
        var end = text.startIndex
        var used = 0
        for index in text.indices {
            let size = text[index].utf16.count
            if used + size > limit {
                break
            }
            used += size
            end = text.index(after: index)
        }
        if end == text.startIndex {
            end = text.index(after: text.startIndex)
        }
        let window = text[text.startIndex ..< end]
        let breaks = [window.range(of: "\n\n", options: .backwards), window.range(of: "\n", options: .backwards), window.range(of: " ", options: .backwards)]
        let point = breaks.compactMap { $0 }.first { window.distance(from: window.startIndex, to: $0.lowerBound) >= window.count / 2 }
        let offset = { (index: String.Index) in text.utf16.distance(from: text.utf16.startIndex, to: index) }
        guard let point else {
            return (offset(end), offset(end))
        }
        return (offset(point.lowerBound), offset(point.upperBound))
    }
}

struct TelegramBotTextBuilder {
    private(set) var text = ""
    private(set) var length = 0
    private(set) var entities: [TelegramBotEntity] = []

    mutating func append(_ string: String) {
        text += string
        length += string.utf16.count
    }

    mutating func append(_ formatted: TelegramBotFormatted) {
        let base = length
        entities += formatted.entities.map { entity in
            var copy = entity
            copy.offset += base
            return copy
        }
        append(formatted.text)
    }

    mutating func mark(_ type: String, from start: Int, url: String? = nil, language: String? = nil) {
        guard length > start else { return }
        entities.append(TelegramBotEntity(type, offset: start, length: length - start, url: url, language: language))
    }

    var formatted: TelegramBotFormatted {
        return TelegramBotFormatted(text, entities: entities)
    }
}

public enum TelegramBotMarkdown {
    public static let foldLines = 6
    public static let foldLength = 700
    public static let richBytes = 30000
    public static let richLines = 400

    public static func render(_ source: String) -> TelegramBotFormatted {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out = TelegramBotTextBuilder()
        var index = 0
        var first = true
        func block(_ formatted: TelegramBotFormatted) {
            if !first {
                out.append("\n")
            }
            first = false
            out.append(formatted)
        }
        while index < lines.count {
            let line = lines[index]
            if let fence = fence(line) {
                var body: [String] = []
                index += 1
                while index < lines.count, !closes(lines[index], fence) {
                    body.append(lines[index])
                    index += 1
                }
                index += 1
                var code = TelegramBotTextBuilder()
                code.append(body.joined(separator: "\n"))
                code.mark("pre", from: 0, language: fence.language)
                block(code.formatted)
                continue
            }
            if index + 1 < lines.count, line.contains("|"), let header = cells(line), isDelimiter(lines[index + 1]) {
                var rows = [header]
                index += 2
                while index < lines.count, lines[index].contains("|"), let row = cells(lines[index]) {
                    rows.append(row)
                    index += 1
                }
                var table = TelegramBotTextBuilder()
                table.append(TelegramBotMarkdown.table(rows))
                table.mark("pre", from: 0)
                block(table.formatted)
                continue
            }
            if quoted(line) != nil {
                var quote = TelegramBotTextBuilder()
                var count = 0
                while index < lines.count, let content = quoted(lines[index]) {
                    if count > 0 {
                        quote.append("\n")
                    }
                    quote.append(inline(content))
                    count += 1
                    index += 1
                }
                quote.mark(count > foldLines || quote.length > foldLength ? "expandable_blockquote" : "blockquote", from: 0)
                block(quote.formatted)
                continue
            }
            block(paragraph(line))
            index += 1
        }
        return normalized(out.formatted)
    }

    static func paragraph(_ line: String) -> TelegramBotFormatted {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let heading = heading(trimmed) {
            var out = TelegramBotTextBuilder()
            out.append(inline(heading))
            out.mark("bold", from: 0)
            return out.formatted
        }
        if isRule(trimmed) {
            return TelegramBotFormatted("———")
        }
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let body = line.dropFirst(indent.count)
        if let marker = body.first, "-*+".contains(marker), body.dropFirst().first == " " {
            var item = body.dropFirst(2).drop { $0 == " " }
            var bullet = "•"
            if item.hasPrefix("[ ] ") {
                bullet = "☐"
                item = item.dropFirst(4)
            } else if item.hasPrefix("[x] ") || item.hasPrefix("[X] ") {
                bullet = "☑"
                item = item.dropFirst(4)
            }
            var out = TelegramBotTextBuilder()
            out.append(indent + bullet + " ")
            out.append(inline(String(item)))
            return out.formatted
        }
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 9, let mark = body.dropFirst(digits.count).first, mark == "." || mark == ")", body.dropFirst(digits.count + 1).first == " " {
            var out = TelegramBotTextBuilder()
            out.append(indent + digits + ". ")
            out.append(inline(String(body.dropFirst(digits.count + 2).drop { $0 == " " })))
            return out.formatted
        }
        return inline(line)
    }

    struct Fence {
        let marker: Character
        let count: Int
        let language: String
    }

    static func fence(_ line: String) -> Fence? {
        let lead = line.prefix { $0 == " " }
        guard lead.count <= 3 else { return nil }
        let rest = line.dropFirst(lead.count)
        guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
        let run = rest.prefix { $0 == marker }.count
        guard run >= 3 else { return nil }
        let info = rest.dropFirst(run).trimmingCharacters(in: .whitespaces)
        if marker == "`", info.contains("`") {
            return nil
        }
        let word = info.prefix { !$0.isWhitespace }
        let language = String(word.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "+#.-_".contains($0)) }.prefix(32))
        return Fence(marker: marker, count: run, language: language)
    }

    static func closes(_ line: String, _ fence: Fence) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let run = trimmed.prefix { $0 == fence.marker }.count
        return run >= fence.count && run == trimmed.count
    }

    static func heading(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1 ... 6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var content = rest.trimmingCharacters(in: .whitespaces)
        let closing = content.reversed().prefix { $0 == "#" }.count
        if closing > 0, closing < content.count, content.dropLast(closing).last == " " {
            content = content.dropLast(closing).trimmingCharacters(in: .whitespaces)
        } else if closing == content.count {
            content = ""
        }
        return content
    }

    static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    static func quoted(_ line: String) -> String? {
        let lead = line.prefix { $0 == " " }
        guard lead.count <= 3 else { return nil }
        let rest = line.dropFirst(lead.count)
        guard rest.first == ">" else { return nil }
        let content = rest.dropFirst()
        return String(content.first == " " ? content.dropFirst() : content)
    }

    static func cells(_ line: String) -> [String]? {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|") {
            trimmed.removeLast()
        }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in trimmed {
            if escaped {
                cell.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(character)
            }
        }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }

    static func isDelimiter(_ line: String) -> Bool {
        guard line.contains("-"), let cells = cells(line), !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let core = cell.drop { $0 == ":" }.reversed().drop { $0 == ":" }
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    static func table(_ rows: [[String]]) -> String {
        let plain = rows.map { $0.map { inline($0).text } }
        let columns = plain.map(\.count).max() ?? 0
        var widths = Array(repeating: 0, count: columns)
        for row in plain {
            for (column, cell) in row.enumerated() {
                widths[column] = max(widths[column], cell.count)
            }
        }
        func line(_ row: [String]) -> String {
            let padded = (0 ..< columns).map { column -> String in
                let cell = column < row.count ? row[column] : ""
                return cell + String(repeating: " ", count: widths[column] - cell.count)
            }
            return padded.joined(separator: " | ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }
        var lines = [line(plain[0]), widths.map { String(repeating: "-", count: max($0, 1)) }.joined(separator: "-+-")]
        lines += plain.dropFirst().map(line)
        return lines.joined(separator: "\n")
    }

    public static func inline(_ source: String) -> TelegramBotFormatted {
        return inline(Array(source)[...])
    }

    static let emphasis: [(delimiter: [Character], types: [String])] = [
        (Array("***"), ["bold", "italic"]),
        (Array("___"), ["bold", "italic"]),
        (Array("**"), ["bold"]),
        (Array("__"), ["bold"]),
        (Array("~~"), ["strikethrough"]),
        (Array("*"), ["italic"]),
        (Array("_"), ["italic"]),
    ]

    static func inline(_ chars: ArraySlice<Character>) -> TelegramBotFormatted {
        var out = TelegramBotTextBuilder()
        var index = chars.startIndex
        let end = chars.endIndex
        scan: while index < end {
            let character = chars[index]
            if character == "\\", index + 1 < end, chars[index + 1].isASCII, chars[index + 1].isPunctuation || chars[index + 1].isSymbol {
                out.append(String(chars[index + 1]))
                index += 2
                continue
            }
            if character == "`" {
                let run = chars[index...].prefix { $0 == "`" }.count
                if let close = closingTicks(chars, run: run, from: index + run) {
                    var code = String(chars[(index + run) ..< close])
                    if code.count >= 2, code.first == " ", code.last == " ", code.contains(where: { $0 != " " }) {
                        code = String(code.dropFirst().dropLast())
                    }
                    let start = out.length
                    out.append(code)
                    out.mark("code", from: start)
                    index = close + run
                } else {
                    out.append(String(repeating: "`", count: run))
                    index += run
                }
                continue
            }
            if character == "!", index + 1 < end, chars[index + 1] == "[", let link = link(chars, at: index + 1) {
                let start = out.length
                let label = String(chars[link.label])
                out.append(label.isEmpty ? link.url : label)
                out.mark("text_link", from: start, url: link.url)
                index = link.end
                continue
            }
            if character == "[", let link = link(chars, at: index) {
                let start = out.length
                out.append(inline(chars[link.label]))
                out.mark("text_link", from: start, url: link.url)
                index = link.end
                continue
            }
            if character == "<", let close = chars[index...].firstIndex(of: ">"), close > index + 1 {
                let inside = String(chars[(index + 1) ..< close])
                if safeURL(inside) != nil, !inside.contains(" ") {
                    out.append(inside)
                    index = close + 1
                    continue
                }
            }
            for (delimiter, types) in emphasis where opens(chars, at: index, delimiter) {
                if let close = closing(chars, delimiter, from: index + delimiter.count) {
                    let start = out.length
                    out.append(inline(chars[(index + delimiter.count) ..< close]))
                    for type in types {
                        out.mark(type, from: start)
                    }
                    index = close + delimiter.count
                    continue scan
                }
            }
            out.append(String(character))
            index += 1
        }
        return out.formatted
    }

    static func closingTicks(_ chars: ArraySlice<Character>, run: Int, from start: Int) -> Int? {
        var index = start
        while index < chars.endIndex {
            if chars[index] == "`" {
                let length = chars[index...].prefix { $0 == "`" }.count
                if length == run {
                    return index
                }
                index += length
            } else {
                index += 1
            }
        }
        return nil
    }

    static func matches(_ chars: ArraySlice<Character>, at index: Int, _ delimiter: [Character]) -> Bool {
        guard index >= chars.startIndex, index + delimiter.count <= chars.endIndex else { return false }
        return Array(chars[index ..< (index + delimiter.count)]) == delimiter
    }

    static func opens(_ chars: ArraySlice<Character>, at index: Int, _ delimiter: [Character]) -> Bool {
        guard matches(chars, at: index, delimiter) else { return false }
        let after = index + delimiter.count
        guard after < chars.endIndex, !chars[after].isWhitespace, chars[after] != delimiter[0] else { return false }
        if delimiter[0] == "_", index > chars.startIndex, chars[index - 1].isLetter || chars[index - 1].isNumber {
            return false
        }
        return index == chars.startIndex || chars[index - 1] != delimiter[0]
    }

    static func closing(_ chars: ArraySlice<Character>, _ delimiter: [Character], from start: Int) -> Int? {
        var index = start + 1
        while index + delimiter.count <= chars.endIndex {
            if chars[index] == "`", let close = closingTicks(chars, run: chars[index...].prefix { $0 == "`" }.count, from: index + chars[index...].prefix { $0 == "`" }.count) {
                index = close + chars[close...].prefix { $0 == "`" }.count
                continue
            }
            if matches(chars, at: index, delimiter), !chars[index - 1].isWhitespace, chars[index - 1] != delimiter[0] {
                let after = index + delimiter.count
                let followed = after < chars.endIndex ? chars[after] : nil
                if followed != delimiter[0], !(delimiter[0] == "_" && (followed?.isLetter == true || followed?.isNumber == true)) {
                    return index
                }
            }
            index += 1
        }
        return nil
    }

    static func link(_ chars: ArraySlice<Character>, at index: Int) -> (label: Range<Int>, url: String, end: Int)? {
        guard chars[index] == "[" else { return nil }
        var depth = 0
        var close: Int?
        var cursor = index
        while cursor < chars.endIndex {
            if chars[cursor] == "\\" {
                cursor += 2
                continue
            }
            if chars[cursor] == "[" {
                depth += 1
            } else if chars[cursor] == "]" {
                depth -= 1
                if depth == 0 {
                    close = cursor
                    break
                }
            }
            cursor += 1
        }
        guard let close, close + 1 < chars.endIndex, chars[close + 1] == "(" else { return nil }
        var parens = 0
        cursor = close + 1
        var finish: Int?
        while cursor < chars.endIndex {
            if chars[cursor] == "(" {
                parens += 1
            } else if chars[cursor] == ")" {
                parens -= 1
                if parens == 0 {
                    finish = cursor
                    break
                }
            }
            cursor += 1
        }
        guard let finish else { return nil }
        let target = String(chars[(close + 2) ..< finish]).trimmingCharacters(in: .whitespaces)
        let address = target.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        let bare = address.hasPrefix("<") && address.hasSuffix(">") ? String(address.dropFirst().dropLast()) : address
        guard let url = safeURL(bare) else { return nil }
        return ((index + 1) ..< close, url, finish + 1)
    }

    static func safeURL(_ text: String) -> String? {
        let lower = text.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:"), text.count <= 2048, URL(string: text) != nil else {
            return nil
        }
        return text
    }

    static func normalized(_ formatted: TelegramBotFormatted) -> TelegramBotFormatted {
        var entities = formatted.entities.filter { $0.length > 0 }
        let links = entities.filter { $0.type == "text_link" }
        entities.removeAll { entity in
            entity.type == "code" && links.contains { $0.offset <= entity.offset && entity.end <= $0.end }
        }
        let code = entities.filter(\.isCode)
        entities = entities.flatMap { entity -> [TelegramBotEntity] in
            guard entity.isEmphasis else { return [entity] }
            var pieces: [TelegramBotEntity] = []
            var start = entity.offset
            for block in code.sorted(by: { $0.offset < $1.offset }) where block.end > start && block.offset < entity.end {
                if block.offset > start {
                    pieces.append(TelegramBotEntity(entity.type, offset: start, length: block.offset - start))
                }
                start = max(start, block.end)
            }
            if entity.end > start {
                pieces.append(TelegramBotEntity(entity.type, offset: start, length: entity.end - start))
            }
            return pieces
        }
        entities.sort { $0.offset != $1.offset ? $0.offset < $1.offset : $0.length > $1.length }
        return TelegramBotFormatted(formatted.text, entities: entities)
    }

    public static func cut(_ text: Substring, limit: Int) -> (head: String, rest: Substring)? {
        guard let piece = TelegramBotReply.cut(text, limit: limit) else {
            return nil
        }
        guard let open = openFence(piece.head) else {
            return piece
        }
        let marker = String(repeating: String(open.marker), count: open.count)
        guard let shorter = TelegramBotReply.cut(text, limit: max(limit - marker.count - 1, 1)) else {
            return piece
        }
        guard let still = openFence(shorter.head) else {
            return shorter
        }
        let closing = String(repeating: String(still.marker), count: still.count)
        return (shorter.head + "\n" + closing, Substring(closing + still.language + "\n" + shorter.rest))
    }

    static func openFence(_ text: String) -> Fence? {
        var open: Fence?
        for line in text.components(separatedBy: "\n") {
            if let current = open {
                if closes(line, current) {
                    open = nil
                }
            } else if let fence = fence(line) {
                open = fence
            }
        }
        return open
    }

    public static func wantsRich(_ source: String, limit: Int = TelegramBotReply.limit) -> Bool {
        let lines = source.components(separatedBy: "\n")
        let hasTable = zip(lines, lines.dropFirst()).contains { $0.contains("|") && cells($0) != nil && isDelimiter($1) }
        guard !hasTable else { return true }
        let structured = lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return heading(trimmed) != nil || fence(line) != nil || quoted(line) != nil || ["- ", "* ", "+ "].contains { trimmed.hasPrefix($0) }
        }
        return structured && render(source).split(limit: limit).count > 1
    }

    public static func richMarkdown(_ source: String) -> String? {
        var out: [String] = []
        var open: Fence?
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.count <= richLines else { return nil }
        for line in lines {
            if let current = open {
                if closes(line, current) {
                    open = nil
                }
                out.append(line)
                continue
            }
            if let fence = fence(line) {
                open = fence
                out.append(line)
                continue
            }
            out.append(neutralized(line))
        }
        let markdown = out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty, markdown.utf8.count <= richBytes else { return nil }
        return markdown
    }

    static func neutralized(_ line: String) -> String {
        var out = ""
        var ticks = 0
        var chars = Array(line)[...]
        while let character = chars.first {
            if character == "`" {
                let run = chars.prefix { $0 == "`" }.count
                ticks = ticks == 0 ? run : (ticks == run ? 0 : ticks)
                out += String(repeating: "`", count: run)
                chars = chars.dropFirst(run)
                continue
            }
            chars = chars.dropFirst()
            if ticks > 0 {
                out.append(character)
            } else if character == "<" {
                out += "&lt;"
            } else if character == "!", chars.first == "[" {
                continue
            } else {
                out.append(character)
            }
        }
        return out
    }
}

public enum TelegramBotThinking {
    public enum Draft: Equatable {
        case rich
        case plain
        case off
    }

    public static let title = CoreL10n.tr("telegramBotFormat.thinking") //TODOLANG
    public static let draftTitle = CoreL10n.tr("telegramBotFormat.thinking.505") //TODOLANG
    public static let shownSteps = 6
    public static let richSteps = 3

    public static func blocks(_ steps: [String]) -> [[String: Any]] {
        let shown = steps.suffix(richSteps)
        return [["type": "thinking", "text": shown.isEmpty ? draftTitle : shown.joined(separator: "\n")]]
    }

    public static func draft(_ steps: [String]) -> TelegramBotFormatted {
        return message(steps, title: draftTitle)
    }

    public static func message(_ steps: [String], title: String = TelegramBotThinking.title) -> TelegramBotFormatted {
        var out = TelegramBotTextBuilder()
        out.append(title)
        out.mark("italic", from: 0)
        let shown = steps.suffix(shownSteps)
        guard !shown.isEmpty else {
            return out.formatted
        }
        out.append("\n")
        let start = out.length
        out.append(shown.joined(separator: "\n"))
        out.mark(shown.count > 3 ? "expandable_blockquote" : "blockquote", from: start)
        return out.formatted
    }
}
