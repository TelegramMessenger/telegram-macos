import Foundation
import DocumentRecords

public enum DocumentLockdownMarkdown {
    private static let target: String = {
        let plain = #"(?>[^()\\\s>]+)|\\\S"#
        let nested = #"\((?:\#(plain)|\((?:\#(plain)){0,99}\)){0,99}\)"#
        return #"\(\s*<?((?:\#(plain)|\#(nested)){1,99}|[^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#
    }()

    private static func label(_ template: String, alt: String, host: String) -> String {
        template.components(separatedBy: "{alt}").map { $0.replacingOccurrences(of: "{host}", with: host) }.joined(separator: alt)
    }

    public static func sanitize(_ markdown: String, labels: DocumentMarkdownLockdown) -> String? {
        guard labels.isValid, markdown.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        guard var text = replace(#"<img\b[^<>]*>"#, in: markdown, with: { _ in "" }) else { return nil }
        guard let images = replace(#"!\[([^\[\]]*)\]"# + target, in: text, with: { groups in
            let alt = groups[1].trimmingCharacters(in: .whitespaces)
            let host = host(unescaped(groups[2]))
            switch (alt.isEmpty, host) {
            case (false, let host?):
                return label(labels.imageWithAlt, alt: alt, host: host)
            case (true, let host?):
                return label(labels.image, alt: "", host: host)
            case (false, nil):
                return alt
            case (true, nil):
                return ""
            }
        }) else { return nil }
        text = images
        return replace(#"(?<!!)\[([^\[\]]+)\]"# + target, in: text) { groups in
            let label = groups[1]
            guard let host = host(unescaped(groups[2])) else {
                return label
            }
            return label.lowercased().contains(host.lowercased()) ? label : "\(label) (\(host))"
        }
    }

    private static func unescaped(_ link: String) -> String {
        link.replacingOccurrences(of: #"\\([()\\])"#, with: "$1", options: .regularExpression)
    }

    public static func host(_ link: String) -> String? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else {
            return nil
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static let code = #"|((?<![^\n])[ \t]*```(?:[\s\S]*?```|[\s\S]*)|```[\s\S]*?```|`[^`\n]+`)"#

    private static func replace(_ pattern: String, in text: String, with transform: ([String]) -> String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern + code, options: [.caseInsensitive]) else {
            return nil
        }
        let source = text as NSString
        var result = ""
        var last = 0
        var remaining = DocumentTextPolicy.maximumTextUnits
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length)).filter { $0.range(at: $0.numberOfRanges - 1).location == NSNotFound }
        guard matches.count <= DocumentTextPolicy.maximumRuns else { return nil }
        for match in matches {
            let count = match.range.location - last
            guard count <= remaining else { return nil }
            result += source.substring(with: NSRange(location: last, length: count))
            remaining -= count
            let groups = (0 ..< match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            let replacement = transform(groups)
            guard replacement.utf16.count <= remaining else { return nil }
            result += replacement
            remaining -= replacement.utf16.count
            last = match.range.location + match.range.length
        }
        guard source.length - last <= remaining else { return nil }
        result += source.substring(from: last)
        return result
    }
}
