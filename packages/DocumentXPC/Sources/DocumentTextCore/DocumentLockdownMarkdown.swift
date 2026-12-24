import Foundation
import DocumentRecords

public enum DocumentLockdownMarkdown {
    private static let target: String = {
        let plain = #"(?>[^()\\\s>]+)|\\\S"#
        let nested = #"\((?:\#(plain)|\((?:\#(plain)){0,99}\)){0,99}\)"#
        return #"\(\s*<?((?:\#(plain)|\#(nested)){1,99}|[^)\s>]+)>?(?:\s+"[^"]*")?\s*\)"#
    }()

    private static let code = #"|((?<![^\n])[ \t]*```(?:[\s\S]*?```|[\s\S]*)|```[\s\S]*?```|`[^`\n]+`)"#
    private static let imgTagRegex = try? NSRegularExpression(pattern: #"<img\b[^<>]*>"# + code, options: [.caseInsensitive])
    static let imageRegex = try? NSRegularExpression(pattern: #"!\[([^\[\]]*)\]"# + target + code, options: [.caseInsensitive])
    static let linkRegex = try? NSRegularExpression(pattern: #"(?<!!)\[([^\[\]]+)\]"# + target + code, options: [.caseInsensitive])

    private static func label(_ template: String, alt: String, host: String) -> String {
        template.components(separatedBy: "{alt}").map { $0.replacingOccurrences(of: "{host}", with: host) }.joined(separator: alt)
    }

    public static func sanitize(_ markdown: String, labels: DocumentMarkdownLockdown) -> String? {
        guard labels.isValid, markdown.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        guard let text = replace(imgTagRegex, containing: "<", in: markdown, with: { _ in "" }) else { return nil }
        guard let images = replace(imageRegex, containing: "![", in: text, with: { groups in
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
        return replace(linkRegex, containing: "](", in: images) { groups in
            let label = groups[1]
            guard let host = host(unescaped(groups[2])) else {
                return label
            }
            return label.lowercased().contains(host.lowercased()) ? label : "\(label) (\(host))"
        }
    }

    static func maskingUnclosedLinks(_ text: String) -> String {
        var units = Array(text.utf16)
        let unclosed = DocumentMarkdownScanner.unclosedLinks(units)
        for index in unclosed { units[index] = 120 }
        return unclosed.isEmpty ? text : String(decoding: units, as: UTF16.self)
    }

    private static func unescaped(_ link: String) -> String {
        guard link.unicodeScalars.contains("\\") else { return link }
        let scalars = link.unicodeScalars
        var result = String.UnicodeScalarView()
        result.reserveCapacity(link.utf8.count)
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            let nextIndex = scalars.index(after: index)
            if scalar == "\\", nextIndex < scalars.endIndex {
                let next = scalars[nextIndex]
                if next == "(" || next == ")" || next == "\\" {
                    result.append(next)
                    index = scalars.index(after: nextIndex)
                    continue
                }
            }
            result.append(scalar)
            index = nextIndex
        }
        return String(result)
    }

    public static func host(_ link: String) -> String? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else {
            return nil
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func replace(_ regex: NSRegularExpression?, containing mark: String, in text: String, with transform: @escaping ([String]) -> String) -> String? {
        guard let regex = regex else { return nil }
        guard text.range(of: mark, options: .literal) != nil else { return text }
        let source = text as NSString
        let totalLength = source.length
        var result = ""
        var last = 0
        var remaining = DocumentTextPolicy.maximumTextUnits
        var matchCount = 0
        var failed = false
        var reserved = false
        regex.enumerateMatches(in: mark == "<" ? text : maskingUnclosedLinks(text), range: NSRange(location: 0, length: totalLength)) { match, _, stop in
            guard let match = match else { return }
            let groupCount = match.numberOfRanges - 1
            guard match.range(at: groupCount).location == NSNotFound else { return }
            matchCount += 1
            if matchCount > DocumentTextPolicy.maximumRuns {
                failed = true
                stop.pointee = true
                return
            }
            if !reserved {
                result.reserveCapacity(text.utf8.count)
                reserved = true
            }
            let count = match.range.location - last
            if count > remaining {
                failed = true
                stop.pointee = true
                return
            }
            if count > 0 {
                result += source.substring(with: NSRange(location: last, length: count))
                remaining -= count
            }
            let groups = (0 ..< groupCount).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            let replacement = transform(groups)
            let replacementCount = replacement.utf16.count
            if replacementCount > remaining {
                failed = true
                stop.pointee = true
                return
            }
            if replacementCount > 0 {
                result += replacement
                remaining -= replacementCount
            }
            last = match.range.location + match.range.length
        }
        if failed { return nil }
        if matchCount == 0 {
            return totalLength <= remaining ? text : nil
        }
        guard totalLength - last <= remaining else { return nil }
        if last < totalLength {
            result += source.substring(from: last)
        }
        return result
    }
}
