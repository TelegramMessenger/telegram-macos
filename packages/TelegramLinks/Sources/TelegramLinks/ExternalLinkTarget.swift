import Foundation

public struct ExternalLinkTarget {
    public let url: URL
    public let unescapedHost: String?
    private let escaped: String
    private static let longestDisplay = 4_096

    public init?(_ link: String, isEmail: (String) -> Bool) {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines), parts = link.components(separatedBy: "#")
        var normalized = parts.count > 2 ? parts[0] + "#" + parts[1...].joined(separator: "%23") : link
        if isEmail(normalized) {
            if !normalized.hasPrefix("mailto:") {
                normalized = "mailto:" + normalized
            }
        } else if !normalized.hasPrefix("http:") && !normalized.hasPrefix("https:") && !normalized.hasPrefix("ftp:") {
            if let range = normalized.range(of: "://") {
                if normalized[..<range.lowerBound].count > 10, normalized[..<range.lowerBound].range(of: "^[A-Za-z][A-Za-z0-9+-]*$", options: .regularExpression) == nil {
                    normalized = "http://" + normalized
                }
            } else if !normalized.hasPrefix("mailto:") {
                normalized = "http://" + normalized
            }
        }

        let escaped = escape(with: normalized)
        let unescapedURL = URL(string: normalized)
        guard let url = URL(string: escaped) ?? unescapedURL, !url.isFileURL else {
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
        let address = url.host == unescapedHost ? url.absoluteString.removingPercentEncoding ?? url.absoluteString : escaped
        guard address.utf16.count > Self.longestDisplay else { return address }
        let site = url.host.map { "\(url.scheme ?? "")://\($0)/" } ?? address
        return String(site.unicodeScalars.prefix(Self.longestDisplay)) + "…"
    }

    public var openURL: URL {
        let appStoreDomain = "itunes.apple.com"
        let path = url.absoluteString
        guard let host = url.host, host == appStoreDomain || host.hasSuffix("." + appStoreDomain), let range = path.range(of: appStoreDomain) else {
            return url
        }
        return URL(string: "itms://" + path[range.lowerBound...]) ?? url
    }
}
