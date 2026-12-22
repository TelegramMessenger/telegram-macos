import Foundation

public struct ExternalLinkTarget {
    public let url: URL
    public let unescapedHost: String?
    private let escaped: String

    public init?(_ link: String, isEmail: (String) -> Bool) {
        var reversed = String(link.reversed())
        while reversed.components(separatedBy: "#").count > 2 {
            if let index = reversed.range(of: "#") {
                reversed.replaceSubrange(index, with: "32%")
            }
        }
        var normalized = String(reversed.reversed())
        if isEmail(normalized) {
            if !normalized.hasPrefix("mailto:") {
                normalized = "mailto:" + normalized
            }
        } else if !normalized.hasPrefix("http:") && !normalized.hasPrefix("https:") && !normalized.hasPrefix("ftp:") {
            if let range = normalized.range(of: "://") {
                if normalized.utf16.count > 10, range.lowerBound > normalized.index(normalized.startIndex, offsetBy: 10), normalized[..<range.lowerBound].range(of: "^[A-Za-z][A-Za-z0-9+-]*$", options: .regularExpression) == nil {
                    normalized = "http://" + normalized
                }
            } else if !normalized.hasPrefix("mailto:") {
                normalized = "http://" + normalized
            }
        }

        let escaped = escape(with: normalized)
        let unescapedURL = URL(string: normalized)
        guard let url = URL(string: escaped) ?? unescapedURL else {
            return nil
        }
        self.url = url
        self.escaped = escaped
        self.unescapedHost = unescapedURL?.host
    }

    public var idnASCIIHost: String? {
        guard let host = url.host,
              let asciiHost = (host as NSString).addingPercentEncoding(withAllowedCharacters: .urlHostAllowed)
                .flatMap({ URL(string: "http://\($0)")?.host }),
              asciiHost.lowercased().hasPrefix("xn--") || asciiHost.contains("xn--") else {
            return nil
        }
        return asciiHost
    }

    public var displayURL: String {
        if url.host == unescapedHost {
            return url.absoluteString.removingPercentEncoding ?? url.absoluteString
        }
        return escaped
    }

    public var openURL: URL {
        let path = url.absoluteString
        let appStoreDomain = "itunes.apple.com"
        if path.contains(appStoreDomain) {
            let path = path as NSString
            let suffix = path.substring(from: path.range(of: appStoreDomain).location)
            return URL(string: "itms://" + suffix) ?? url
        }
        return url
    }
}
