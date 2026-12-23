import Foundation
import DocumentXPC

extension DocumentParser {
    @available(macOS 12.0, *)
    static func importMarkdown(data: Data, sanitized: Bool = false) -> DocumentMarkdownText? {
        guard !data.isEmpty, data.count <= 2_097_152, let string = try? NSAttributedString(markdown: data, options: .init()), string.length <= 400_000 else { return nil }
        var runs: [DocumentMarkdownText.Run] = []
        var valid = true
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, stop in
            guard runs.count < 20_000 else { valid = false; stop.pointee = true; return }
            var components: [DocumentMarkdownText.Component] = []
            if let intent = attributes[NSAttributedString.Key("NSPresentationIntent")] as? PresentationIntent {
                guard intent.components.count <= 128 else { valid = false; stop.pointee = true; return }
                for component in intent.components {
                    let kind: Int
                    var value = 0
                    var hint: String?
                    var columns: [Int] = []
                    switch component.kind {
                    case .paragraph: kind = 0
                    case let .header(level): kind = 1; value = level
                    case .orderedList: kind = 2
                    case .unorderedList: kind = 3
                    case let .listItem(ordinal): kind = 4; value = ordinal
                    case let .codeBlock(languageHint): kind = 5; hint = languageHint
                    case .blockQuote: kind = 6
                    case .thematicBreak: kind = 7
                    case let .table(values): kind = 8; columns = values.map { $0.alignment.rawValue }
                    case .tableHeaderRow: kind = 9
                    case let .tableRow(rowIndex): kind = 10; value = rowIndex
                    case let .tableCell(columnIndex): kind = 11; value = columnIndex
                    @unknown default: valid = false; stop.pointee = true; return
                    }
                    components.append(.init(identity: component.identity, kind: kind, value: value, hint: hint, columns: columns))
                }
            }
            func url(_ key: NSAttributedString.Key) -> String? {
                (attributes[key] as? URL)?.absoluteString ?? (attributes[key] as? String)
            }
            let inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
            let link = sanitized ? DocumentTextPolicy.safeLink(url(.link)) : url(.link)
            runs.append(.init(location: range.location, length: range.length, components: components, inline: inline, link: link, image: sanitized ? nil : url(NSAttributedString.Key("NSImageURL")), alternate: attributes[NSAttributedString.Key("NSAlternateDescription")] as? String))
        }
        guard valid else { return nil }
        let result = withoutRawHTML(text: string.string, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }

    static let blockHTMLIntent: UInt = 0x200

    @available(macOS 12.0, *)
    static func withoutRawHTML(text: String, runs: [DocumentMarkdownText.Run]) -> DocumentMarkdownText {
        guard runs.contains(where: { $0.inline & blockHTMLIntent != 0 }) else {
            return DocumentMarkdownText(text: text, runs: runs)
        }
        let source = text as NSString
        let kept = NSMutableString()
        var keptRuns: [DocumentMarkdownText.Run] = []
        let identities = Set(runs.flatMap { $0.components.map(\.identity) })
        var identity = identities.max() ?? 0
        var available = 10_000 - identities.count
        for run in runs {
            let range = NSRange(location: run.location, length: run.length)
            guard range.location >= 0, NSMaxRange(range) <= source.length else { continue }
            guard run.inline & blockHTMLIntent != 0 else {
                keptRuns.append(.init(location: kept.length, length: run.length, components: run.components, inline: run.inline, link: run.link, image: run.image, alternate: run.alternate))
                kept.append(source.substring(with: range))
                continue
            }
            guard run.components.count < 128 else { continue }
            for block in DocumentMarkdownHTML.blocks(source.substring(with: range)) {
                guard available > 0, identity < 100_000, keptRuns.count < 20_000 else { break }
                identity += 1
                available -= 1
                let leaf = DocumentMarkdownText.Component(identity: identity, kind: block.code ? 5 : 0)
                keptRuns.append(.init(location: kept.length, length: (block.text as NSString).length, components: [leaf] + run.components, inline: 0, link: nil, image: nil, alternate: nil))
                kept.append(block.text)
            }
        }
        return DocumentMarkdownText(text: kept as String, runs: keptRuns)
    }
}

enum DocumentMarkdownHTML {
    struct Block: Equatable {
        let text: String
        let code: Bool
    }

    private static let breaking: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "caption", "center", "dd", "details", "dialog", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li",
        "main", "nav", "ol", "p", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]
    private static let cells: Set<String> = ["td", "th"]
    private static let hidden: Set<String> = ["script", "style"]
    private static let named: [String: Unicode.Scalar] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "copy": "©", "reg": "®", "trade": "™", "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·", "bull": "•", "times": "×", "deg": "°", "larr": "←", "rarr": "→", "laquo": "«", "raquo": "»", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”"]
    private static let whitespace: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r", "\u{0C}"]

    private struct Source {
        let scalars: [Unicode.Scalar]
        let nextClose: [Int32]
        let nextDouble: [Int32]
        let nextSingle: [Int32]

        init(_ html: String) {
            scalars = Array(html.unicodeScalars)
            let count = Int32(scalars.count)
            var close = [Int32](repeating: count, count: scalars.count + 1)
            var double = close
            var single = close
            var index = scalars.count - 1
            while index >= 0 {
                close[index] = scalars[index] == ">" ? Int32(index) : close[index + 1]
                double[index] = scalars[index] == "\"" ? Int32(index) : double[index + 1]
                single[index] = scalars[index] == "'" ? Int32(index) : single[index + 1]
                index -= 1
            }
            nextClose = close
            nextDouble = double
            nextSingle = single
        }

        var count: Int { scalars.count }

        func starts(at index: Int, with prefix: String) -> Bool {
            var position = index
            for expected in prefix.unicodeScalars {
                guard position < scalars.count, scalars[position] == expected else { return false }
                position += 1
            }
            return true
        }

        func find(_ needle: String, from index: Int) -> Int? {
            var position = index
            while position < scalars.count {
                if starts(at: position, with: needle) { return position }
                position += 1
            }
            return nil
        }

        func name(at index: Int) -> (name: String, end: Int)? {
            guard index < scalars.count, isLetter(scalars[index]) else { return nil }
            var position = index
            var name = String.UnicodeScalarView()
            while position < scalars.count, isNameScalar(scalars[position]) {
                guard name.count < 64 else { return nil }
                name.append(scalars[position])
                position += 1
            }
            return (String(name).lowercased(), position)
        }

        func tag(at index: Int) -> (name: String, closing: Bool, end: Int)? {
            let closing = index + 1 < scalars.count && scalars[index + 1] == "/"
            guard let (name, start) = name(at: index + (closing ? 2 : 1)) else { return nil }
            var position = start
            while position < scalars.count {
                let close = Int(nextClose[position]), double = Int(nextDouble[position]), single = Int(nextSingle[position])
                guard close < scalars.count else { return nil }
                if close < double && close < single { return (name, closing, close + 1) }
                let quote = min(double, single)
                let end = Int(quote == double ? nextDouble[quote + 1] : nextSingle[quote + 1])
                guard end < scalars.count else { return (name, closing, close + 1) }
                position = end + 1
            }
            return nil
        }

        func closing(_ name: String, from index: Int) -> Int {
            var position = index
            while let start = find("</", from: position) {
                if let candidate = self.name(at: start + 2), candidate.name == name {
                    return min(scalars.count, Int(nextClose[candidate.end]) + 1)
                }
                position = start + 2
            }
            return scalars.count
        }

        func entity(at index: Int) -> (value: Unicode.Scalar, end: Int)? {
            var position = index + 1
            var body = String.UnicodeScalarView()
            while position < scalars.count, scalars[position] != ";", body.count < 32 {
                body.append(scalars[position])
                position += 1
            }
            guard position < scalars.count, scalars[position] == ";", !body.isEmpty else { return nil }
            let name = String(body)
            let value: Unicode.Scalar?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                value = UInt32(name.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }
            } else if name.hasPrefix("#") {
                value = UInt32(name.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }
            } else {
                value = named[name]
            }
            guard let value, value != "\u{0}" else { return nil }
            return (value, position + 1)
        }
    }

    static func blocks(_ html: String) -> [Block] {
        let source = Source(html)
        var result: [Block] = []
        var text = String.UnicodeScalarView()
        var space = false
        var code = false
        func flush() {
            if code {
                while text.first == "\n" || text.first == "\r" { text.removeFirst() }
                while text.last == "\n" || text.last == "\r" { text.removeLast() }
            }
            if !text.isEmpty { result.append(Block(text: String(text), code: code)) }
            text = String.UnicodeScalarView()
            space = false
        }
        func append(_ scalar: Unicode.Scalar) {
            if code {
                text.append(scalar)
            } else if whitespace.contains(scalar) {
                space = !text.isEmpty
            } else {
                if space { text.append(" ") }
                space = false
                text.append(scalar)
            }
        }
        var index = 0
        while index < source.count {
            let scalar = source.scalars[index]
            if scalar == "<" {
                if source.starts(at: index, with: "<!--") {
                    index = source.find("-->", from: index + 4).map { $0 + 3 } ?? source.count
                    continue
                }
                if source.starts(at: index, with: "<?") {
                    index = source.find("?>", from: index + 2).map { $0 + 2 } ?? source.count
                    continue
                }
                if source.starts(at: index, with: "<![CDATA[") {
                    index = source.find("]]>", from: index + 9).map { $0 + 3 } ?? source.count
                    continue
                }
                if source.starts(at: index, with: "<!"), index + 2 < source.count, isLetter(source.scalars[index + 2]) {
                    index = min(source.count, Int(source.nextClose[index + 2]) + 1)
                    continue
                }
                if let tag = source.tag(at: index) {
                    index = tag.end
                    if !tag.closing, hidden.contains(tag.name) {
                        index = source.closing(tag.name, from: index)
                    } else if tag.name == "pre" {
                        flush()
                        code = !tag.closing
                    } else if breaking.contains(tag.name) {
                        flush()
                    } else if cells.contains(tag.name), !tag.closing, !code, !text.isEmpty {
                        space = true
                    }
                    continue
                }
            }
            if scalar == "&", let entity = source.entity(at: index) {
                append(entity.value)
                index = entity.end
                continue
            }
            append(scalar)
            index += 1
        }
        flush()
        return result
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar)
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        isLetter(scalar) || ("0" ... "9").contains(scalar) || scalar == "-" || scalar == ":"
    }
}
