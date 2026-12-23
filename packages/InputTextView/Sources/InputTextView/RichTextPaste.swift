import Foundation
import InputView

func rtfLinkIsSelfReferential(text: String, url: String) -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !url.isEmpty else {
        return false
    }

    var candidates: Set<String> = []
    var target = url
    if target.lowercased().hasPrefix("mailto:") {
        target = String(target.dropFirst("mailto:".count))
    }
    candidates.insert(target)
    if let decoded = target.removingPercentEncoding {
        candidates.insert(decoded)
    }

    var forms: Set<String> = [text, text + "/"]
    if !text.contains("://") {
        for scheme in ["http://", "https://"] {
            forms.insert(scheme + text)
            forms.insert(scheme + text + "/")
        }
    }
    return !candidates.isDisjoint(with: forms)
}

public struct RichTextPaste {
    public struct Run {
        public let text: String
        public let font: NSFont?
        public let link: String?
        public let underline: Int?
        public let strikethrough: Int?
        public let attachment: NSTextAttachment?

        public init(text: String, font: NSFont? = nil, link: String? = nil, underline: Int? = nil, strikethrough: Int? = nil, attachment: NSTextAttachment? = nil) {
            self.text = text
            self.font = font
            self.link = link
            self.underline = underline
            self.strikethrough = strikethrough
            self.attachment = attachment
        }
    }

    public let state: Updated_ChatTextInputState
    public let attachments: [NSTextAttachment]

    public init(text: String) {
        self.init(runs: [Run(text: text)])
    }

    public init(runs: [Run]) {
        let source = runs.map(\.text).joined() as NSString
        let newlines = NSCharacterSet.newlines as NSCharacterSet
        var lower = 0
        while lower < source.length, newlines.characterIsMember(source.character(at: lower)) {
            lower += 1
        }
        var upper = source.length
        while upper > lower, newlines.characterIsMember(source.character(at: upper - 1)) {
            upper -= 1
        }
        var attributes: [ChatTextInputAttribute] = []
        var attachments: [NSTextAttachment] = []
        var links: [(range: Range<Int>, url: String)] = []
        var start = 0
        for run in runs {
            let end = start + (run.text as NSString).length
            defer { start = end }
            guard max(start, lower) < min(end, upper) else { continue }
            let range = max(start, lower) - lower ..< min(end, upper) - lower
            if let attachment = run.attachment {
                attachments.append(attachment)
            }
            if let url = run.link {
                if let last = links.last, last.url == url, last.range.upperBound == range.lowerBound {
                    links[links.count - 1].range = last.range.lowerBound ..< range.upperBound
                } else {
                    links.append((range, url))
                }
                continue
            }
            if let traits = run.font?.fontDescriptor.symbolicTraits {
                if traits.contains(.monoSpace) {
                    attributes.append(.code(range))
                } else {
                    if traits.contains(.bold) { attributes.append(.bold(range)) }
                    if traits.contains(.italic) { attributes.append(.italic(range)) }
                }
            }
            if let style = run.strikethrough, style != 0 { attributes.append(.strikethrough(range)) }
            if let style = run.underline, style != 0 { attributes.append(.underline(range)) }
        }
        let text = source.substring(with: NSRange(location: lower, length: upper - lower))
        let units = text as NSString
        for link in links where !rtfLinkIsSelfReferential(text: units.substring(with: NSRange(location: link.range.lowerBound, length: link.range.count)), url: link.url) {
            attributes.append(.url(link.range, link.url))
        }
        self.state = Updated_ChatTextInputState(string: text, attributes: attributes)
        self.attachments = attachments
    }
}
