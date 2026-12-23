import Foundation

public struct PastedTextAttachment: Equatable {
    public let data: Data
    public let filename: String

    public init(data: Data, filename: String) {
        self.data = data
        self.filename = filename
    }
}

public struct PastedTextRun: Equatable {
    public let text: String
    public let isBold: Bool
    public let isItalic: Bool
    public let isMonospaced: Bool
    public let link: String?
    public let underline: Int?
    public let strikethrough: Int?
    public let attachment: PastedTextAttachment?

    public init(text: String, isBold: Bool = false, isItalic: Bool = false, isMonospaced: Bool = false, link: String? = nil, underline: Int? = nil, strikethrough: Int? = nil, attachment: PastedTextAttachment? = nil) {
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isMonospaced = isMonospaced
        self.link = link
        self.underline = underline
        self.strikethrough = strikethrough
        self.attachment = attachment
    }
}

public struct PastedText: Equatable {
    public enum Style: Equatable {
        case bold(Range<Int>)
        case italic(Range<Int>)
        case code(Range<Int>)
        case strikethrough(Range<Int>)
        case underline(Range<Int>)
        case url(Range<Int>, String)
    }

    public let text: String
    public let styles: [Style]
    public let attachments: [PastedTextAttachment]

    public init(runs: [PastedTextRun]) {
        let units = runs.flatMap { Array($0.text.utf16) }
        let lower = units.firstIndex { !Self.isNewline($0) } ?? units.count
        let upper = units.lastIndex { !Self.isNewline($0) }.map { $0 + 1 } ?? lower
        var styles: [Style] = []
        var attachments: [PastedTextAttachment] = []
        var links: [(range: Range<Int>, url: String)] = []
        var start = 0
        for run in runs {
            let end = start + run.text.utf16.count
            defer { start = end }
            guard max(start, lower) < min(end, upper) else { continue }
            let range = max(start, lower) - lower ..< min(end, upper) - lower
            if let attachment = run.attachment {
                attachments.append(attachment)
            }
            if let url = run.link {
                if let last = links.last, last.url.utf8.elementsEqual(url.utf8), last.range.upperBound == range.lowerBound {
                    links[links.count - 1].range = last.range.lowerBound ..< range.upperBound
                } else {
                    links.append((range, url))
                }
                continue
            }
            if run.isMonospaced {
                styles.append(.code(range))
            } else {
                if run.isBold { styles.append(.bold(range)) }
                if run.isItalic { styles.append(.italic(range)) }
            }
            if let style = run.strikethrough, style != 0 { styles.append(.strikethrough(range)) }
            if let style = run.underline, style != 0 { styles.append(.underline(range)) }
        }
        let kept = units[lower ..< upper]
        for link in links {
            let label = String(decoding: kept[lower + link.range.lowerBound ..< lower + link.range.upperBound], as: UTF16.self)
            if !Self.isSelfReferential(label: label, url: link.url) {
                styles.append(.url(link.range, link.url))
            }
        }
        self.text = String(decoding: kept, as: UTF16.self)
        self.styles = styles
        self.attachments = attachments
    }

    public static func isSelfReferential(label: String, url: String) -> Bool {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !url.isEmpty else { return false }
        let prefix = "mailto:"
        let target = url.lowercased().hasPrefix(prefix) ? String(url.dropFirst(prefix.count)) : url
        let prefixes = label.contains("://") ? [""] : ["", "http://", "https://"]
        let forms = prefixes.flatMap { [$0 + label, $0 + label + "/"] }
        func matches(_ value: String) -> Bool { forms.contains { $0.utf8.elementsEqual(value.utf8) } }
        return matches(target) || target.removingPercentEncoding.map(matches) == true
    }

    private static func isNewline(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.newlines.contains) == true
    }
}
