import Foundation
import TelegramRust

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
        guard let host = url.host else { return nil }
        if host.utf8.allSatisfy({ $0 < 0x80 }) { return host.lowercased().contains("xn--") ? host : nil }
        var out = [UInt8](repeating: 0, count: 256)
        guard telegram_host_name_to_ascii(0, Array(host.utf8), host.utf8.count, &out, out.count) == TELEGRAM_RUST_DONE else { return host }
        let asciiHost = String(decoding: out[2 ..< min(out.count, 2 + (Int(out[0]) | Int(out[1]) << 8))], as: UTF8.self)
        return asciiHost.lowercased().contains("xn--") ? asciiHost : nil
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
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host?.lowercased(), host == appStoreDomain || host.hasSuffix("." + appStoreDomain) else {
            return url
        }
        (parts.scheme, parts.user, parts.password, parts.host) = ("itms", nil, nil, appStoreDomain)
        return parts.url ?? url
    }
}
