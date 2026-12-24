public enum DocumentMarkdownHTML {
    public struct Block: Equatable {
        public let text: String
        public let code: Bool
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

    private struct Source<Scalars: RandomAccessCollection> where Scalars.Element == Unicode.Scalar, Scalars.Index == Int {
        let scalars: Scalars
        let tagEnds: [Int32]

        init(_ scalars: Scalars) {
            self.scalars = scalars
            tagEnds = DocumentMarkdownHTML.tagEnds(scalars)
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

        func end(of needle: String, from index: Int) -> Int {
            var position = index
            while position < scalars.count {
                if starts(at: position, with: needle) { return position + needle.unicodeScalars.count }
                position += 1
            }
            return scalars.count
        }

        func name(at index: Int) -> (name: String, end: Int)? {
            guard index < scalars.count, isLetter(scalars[index]) else { return nil }
            var end = index + 1
            while end < scalars.count, isNameScalar(scalars[end]) {
                guard end - index < 64 else { return nil }
                end += 1
            }
            return (text(index ..< end).lowercased(), end)
        }

        func tag(at index: Int) -> (name: String, closing: Bool, end: Int)? {
            let closing = index + 1 < scalars.count && scalars[index + 1] == "/"
            guard let (name, end) = name(at: index + (closing ? 2 : 1)), tagEnds[end] >= 0 else { return nil }
            return (name, closing, Int(tagEnds[end]))
        }

        func closing(_ name: String, from index: Int) -> Int {
            var position = end(of: "</", from: index)
            while position < scalars.count {
                if let candidate = self.name(at: position), candidate.name == name { return end(of: ">", from: candidate.end) }
                position = end(of: "</", from: position)
            }
            return scalars.count
        }

        func entity(at index: Int) -> (value: Unicode.Scalar, end: Int)? {
            let start = index + 1
            var end = start
            while end < scalars.count, end - start < 32, scalars[end] != ";" { end += 1 }
            guard end > start, end < scalars.count, scalars[end] == ";" else { return nil }
            let name = text(start ..< end)
            let value: Unicode.Scalar?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                value = UInt32(name.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }
            } else if name.hasPrefix("#") {
                value = UInt32(name.dropFirst(), radix: 10).flatMap { Unicode.Scalar($0) }
            } else {
                value = named[name]
            }
            guard let value, value != "\u{0}" else { return nil }
            return (value, end + 1)
        }

        private func text(_ range: Range<Int>) -> String {
            var text = String.UnicodeScalarView()
            for position in range { text.append(scalars[position]) }
            return String(text)
        }
    }

    public static func blocks(_ html: String) -> [Block] {
        blocks(Array(html.unicodeScalars))
    }

    static func blocks<Scalars: RandomAccessCollection>(_ scalars: Scalars) -> [Block] where Scalars.Element == Unicode.Scalar, Scalars.Index == Int {
        let source = Source(scalars)
        var result: [Block] = []
        var text = String.UnicodeScalarView()
        var space = false
        var code = false
        func flush() {
            if code, let last = text.lastIndex(where: { !isLineBreak($0) }) { text.removeSubrange(text.index(after: last)...) }
            if !text.isEmpty { result.append(Block(text: String(text), code: code)) }
            text = String.UnicodeScalarView()
            space = false
        }
        func append(_ scalar: Unicode.Scalar) {
            if code {
                if !text.isEmpty || !isLineBreak(scalar) { text.append(scalar) }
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
            let scalar = scalars[index]
            if scalar == "<" {
                if source.starts(at: index, with: "<!--") {
                    index = source.end(of: "-->", from: index + 4)
                    continue
                }
                if source.starts(at: index, with: "<?") {
                    index = source.end(of: "?>", from: index + 2)
                    continue
                }
                if source.starts(at: index, with: "<![CDATA[") {
                    index = source.end(of: "]]>", from: index + 9)
                    continue
                }
                if source.starts(at: index, with: "<!"), index + 2 < source.count, isLetter(scalars[index + 2]) {
                    index = source.end(of: ">", from: index + 2)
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

    static func tagEnds<Scalars: RandomAccessCollection>(_ scalars: Scalars) -> [Int32] where Scalars.Element == Unicode.Scalar, Scalars.Index == Int {
        var ends = [Int32](repeating: -1, count: scalars.count + 1)
        var end: Int32 = -1
        var close: Int32 = -1
        var double: Int?
        var single: Int?
        var index = scalars.count
        while index > 0 {
            index -= 1
            switch scalars[index] {
            case ">":
                close = Int32(index + 1)
                end = close
            case "\"":
                end = double.map { ends[$0 + 1] } ?? close
                double = index
            case "'":
                end = single.map { ends[$0 + 1] } ?? close
                single = index
            default:
                break
            }
            ends[index] = end
        }
        return ends
    }

    private static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r"
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar)
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        isLetter(scalar) || ("0" ... "9").contains(scalar) || scalar == "-" || scalar == ":"
    }
}
