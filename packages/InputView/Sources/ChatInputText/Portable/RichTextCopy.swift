import Foundation
import PlatformServices

public struct RichTextCopy {
    public enum Style: Equatable {
        case quote, pre, link(String), bold, italic, underline, strikethrough, code

        fileprivate var isBlock: Bool { self == .quote || self == .pre }

        fileprivate var depth: Int {
            switch self {
            case .quote: return 0
            case .pre: return 1
            case .link: return 2
            case .bold: return 3
            case .italic: return 4
            case .underline: return 5
            case .strikethrough: return 6
            case .code: return 7
            }
        }
    }

    private struct Run {
        let marks: [Int]
        var text = String.UnicodeScalarView()
    }

    private struct LinkBudget {
        private var left = 1 << 20

        mutating func take(_ url: String) -> Bool {
            guard url.utf8.count <= left else { return false }
            left -= url.utf8.count
            return true
        }
    }

    private static let flow = -1
    private static let linkSchemes: Set<String> = ["http", "https", "tg", "ton", "tonsite", "mailto", "tel"]
    private static let linkCharacters = CharacterSet(charactersIn: "!"..."~").subtracting(CharacterSet(charactersIn: "\"<>\\^`{|}"))

    private let text: String
    private let styles: [Style]
    private let runs: [Run]

    public init(_ text: String, styles: [(range: Range<Int>, style: Style)]) {
        let marks = styles.compactMap { mark -> (range: Range<Int>, style: Style)? in
            guard !mark.range.isEmpty else { return nil }
            guard case let .link(url) = mark.style else { return mark }
            return Self.safeLink(url).map { (mark.range, .link($0)) }
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        self.text = text
        self.styles = marks.map(\.style)
        runs = Self.runs(text, marks: marks)
    }

    private static func safeLink(_ url: String) -> String? {
        guard let colon = url.unicodeScalars.firstIndex(of: ":"),
              linkSchemes.contains(String(url.unicodeScalars[..<colon]).lowercased()) else { return nil }
        return url.addingPercentEncoding(withAllowedCharacters: linkCharacters)
    }

    private static func runs(_ text: String, marks: [(range: Range<Int>, style: Style)]) -> [Run] {
        let edges = Set(marks.flatMap { [$0.range.lowerBound, $0.range.upperBound] }).sorted()
        var open = [[Int]](repeating: [], count: Style.code.depth + 1)
        var runs = [Run(marks: [])]
        var edge = 0, next = 0, offset = 0
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            if edge < edges.count, edges[edge] <= offset {
                while edge < edges.count, edges[edge] <= offset { edge += 1 }
                while next < marks.count, marks[next].range.lowerBound <= offset {
                    open[marks[next].style.depth].append(next)
                    next += 1
                }
                for depth in open.indices {
                    while let last = open[depth].last, marks[last].range.upperBound <= offset { open[depth].removeLast() }
                }
                let active = open.compactMap(\.last)
                if active != runs[runs.count - 1].marks { runs.append(Run(marks: active)) }
            }
            offset += UTF16.width(scalar)
            switch scalar {
            case "\n" where previous == "\r":
                break
            case "\n", "\u{B}", "\u{C}", "\r", "\u{85}", "\u{2028}", "\u{2029}":
                runs[runs.count - 1].text.append("\n")
            case "\t", " "..."~", "\u{A0}"...:
                runs[runs.count - 1].text.append(scalar)
            default:
                break
            }
            previous = scalar
        }
        return runs
    }

    public func write(to pasteboard: PlatformPasteboard, telegram data: Data?) {
        let telegram = PlatformPasteboardType("TelegramTextPboardType")
        let isStyled = runs.contains { !$0.marks.isEmpty && !$0.text.isEmpty }
        pasteboard.declareTypes((isStyled ? [.html, .rtf] : []) + [.string, telegram])
        if let data { pasteboard.setData(data, forType: telegram) }
        if isStyled {
            pasteboard.setString(html, forType: .html)
            pasteboard.setData(Data(rtf.utf8), forType: .rtf)
        }
        pasteboard.setString(text, forType: .string)
    }

    public var html: String {
        var output = "<meta charset=\"utf-8\">"
        var links = LinkBudget()
        var open: [(mark: Int, end: String)] = []
        var lineBreak = "<br>"
        var isHeld = false, endsText = false, isLineEmpty = true, isBroken = false
        func isBlock(_ mark: Int) -> Bool { mark != Self.flow && styles[mark].isBlock }
        for run in runs where !run.text.isEmpty {
            let marks = run.marks.first.map(isBlock) == true ? run.marks : [Self.flow] + run.marks
            let shared = zip(open, marks).prefix { $0.mark == $1 }.count
            if open[shared...].contains(where: { isBlock($0.mark) }) || marks[shared...].contains(where: isBlock) {
                if isHeld, !endsText { output += lineBreak }
                isBroken = !isHeld && !isLineEmpty
                isHeld = false
                isLineEmpty = true
                lineBreak = marks.contains { $0 != Self.flow && styles[$0] == .pre } ? "\n" : "<br>"
            }
            for mark in open[shared...].reversed() { output += mark.end }
            open.removeSubrange(shared...)
            for mark in marks[shared...] {
                let tag = mark == Self.flow ? (start: "<span style=\"white-space:pre-wrap\">", end: "</span>") : Self.htmlTag(styles[mark], links: &links)
                output += tag.start
                open.append((mark, tag.end))
            }
            for scalar in run.text {
                if scalar == "\n" {
                    if !isBroken {
                        if isHeld { output += lineBreak }
                        isHeld = true
                        endsText = !isLineEmpty
                    }
                    isBroken = false
                    isLineEmpty = true
                } else {
                    if isHeld { output += lineBreak }
                    isHeld = false
                    isBroken = false
                    isLineEmpty = false
                    Self.appendHTML(scalar, to: &output)
                }
            }
        }
        if isHeld { output += lineBreak }
        for mark in open.reversed() { output += mark.end }
        return output
    }

    private static func htmlTag(_ style: Style, links: inout LinkBudget) -> (start: String, end: String) {
        switch style {
        case .quote: return ("<blockquote style=\"white-space:pre-wrap\">", "</blockquote>")
        case .pre: return ("<pre><code>", "</code></pre>")
        case let .link(url):
            guard links.take(url) else { return ("", "") }
            var start = "<a href=\""
            for scalar in url.unicodeScalars { appendHTML(scalar, to: &start) }
            return (start + "\">", "</a>")
        case .bold: return ("<b>", "</b>")
        case .italic: return ("<i>", "</i>")
        case .underline: return ("<u>", "</u>")
        case .strikethrough: return ("<s>", "</s>")
        case .code: return ("<code>", "</code>")
        }
    }

    private static func appendHTML(_ scalar: Unicode.Scalar, to output: inout String) {
        switch scalar {
        case "&": output += "&amp;"
        case "<": output += "&lt;"
        case ">": output += "&gt;"
        case "\"": output += "&quot;"
        default: output.unicodeScalars.append(scalar)
        }
    }

    public var rtf: String {
        var output = "{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}{\\f1\\fmodern Courier New;}}\n"
        var links = LinkBudget()
        var openLink: Int?
        var isIndented = false, startsLine = true
        for run in runs where !run.text.isEmpty {
            let link = run.marks.first { styles[$0].depth == Style.link("").depth }
            let isQuoted = run.marks.first.map { styles[$0] == .quote } == true
            let words = run.marks.map { Self.rtfWord(styles[$0]) }.joined()
            var isOpen = false
            for scalar in run.text {
                if startsLine, isQuoted != isIndented {
                    output += isQuoted ? "\\pard\\li720 " : "\\pard "
                    isIndented = isQuoted
                }
                startsLine = scalar == "\n"
                if startsLine {
                    if isOpen { output += "}" }
                    if openLink != nil { output += "}}" }
                    isOpen = false
                    openLink = nil
                    output += "\\par\n"
                    continue
                }
                if !isOpen {
                    if link != openLink {
                        if openLink != nil { output += "}}" }
                        openLink = nil
                        if let link, case let .link(url) = styles[link], links.take(url) {
                            output += "{\\field{\\*\\fldinst{HYPERLINK \"\(url)\"}}{\\fldrslt "
                            openLink = link
                        }
                    }
                    output += words.isEmpty ? "{" : "{\(words) "
                    isOpen = true
                }
                Self.appendRTF(scalar, to: &output)
            }
            if isOpen { output += "}" }
        }
        return output + (openLink == nil ? "}" : "}}}")
    }

    private static func rtfWord(_ style: Style) -> String {
        switch style {
        case .quote, .link: return ""
        case .bold: return "\\b"
        case .italic: return "\\i"
        case .underline: return "\\ul"
        case .strikethrough: return "\\strike"
        case .pre, .code: return "\\f1"
        }
    }

    private static func appendRTF(_ scalar: Unicode.Scalar, to output: inout String) {
        switch scalar {
        case "\\", "{", "}": output += "\\\(scalar)"
        case "\t": output += "\\tab "
        case " "..."~": output.unicodeScalars.append(scalar)
        default:
            for unit in String(scalar).utf16 { output += "\\u\(Int16(bitPattern: unit))?" }
        }
    }
}
