import Foundation

public struct ExternalLinkTarget {
    public let url: URL
    public let unescapedHost: String?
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

        let unescapedURL = URL(string: normalized)
        guard let url = URL(string: escape(with: normalized)) ?? unescapedURL else {
            return nil
        }
        self.url = url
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
        let opened = url.absoluteString.replacingOccurrences(of: "^(https?|ftp):/*", with: "$1://", options: [.regularExpression, .caseInsensitive])
        guard var parts = URLComponents(string: opened) else { return url.absoluteString }
        (parts.user, parts.password) = (nil, nil)
        let address = parts.string ?? opened
        let hostEnd = parts.rangeOfHost.flatMap { $0.isEmpty ? nil : $0.upperBound } ?? address.startIndex
        let host = address[..<hostEnd]
        let site = host.range(of: "%[0-7]", options: .regularExpression) == nil ? Self.readable(host) : String(host)
        let shown = site + Self.readable(address[hostEnd...])
        guard shown.utf16.count > Self.longestDisplay else { return shown }
        return String((site.isEmpty ? shown : site + "/").unicodeScalars.prefix(Self.longestDisplay)) + "…"
    }

    private static func readable(_ text: Substring) -> String {
        guard let decoded = text.removingPercentEncoding else { return String(text) }
        return decoded.unicodeScalars.reduce(into: "") { shown, scalar in
            let properties = scalar.properties
            if properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains(properties.generalCategory) {
                shown += String(scalar).addingPercentEncoding(withAllowedCharacters: CharacterSet()) ?? ""
            } else {
                shown.unicodeScalars.append(scalar)
            }
        }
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
