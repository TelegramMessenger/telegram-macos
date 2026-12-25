import Foundation

package enum MiniAppMediaURLPolicy {
    package static func isAllowed(_ urlString: String) -> Bool {
        guard !urlString.isEmpty, !urlString.contains("\\"),
              !urlString.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return false }
        let parsed = URL(string: urlString)
            ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        guard let url = parsed, url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              var host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host = String(host.dropLast()) }
        guard !host.isEmpty else { return false }

        if let ipv4 = parseCanonicalIPv4(host) { return isPublicIPv4(ipv4) }
        if host.contains(":") { return parseIPv6(host).map(isPublicIPv6) ?? false }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            let bytes = Array(label.utf8)
            guard !bytes.isEmpty, bytes.count <= 63,
                  bytes.first != UInt8(ascii: "-"), bytes.last != UInt8(ascii: "-"),
                  bytes.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 122) || $0 == UInt8(ascii: "-") }) else { return false }
        }
        guard let tld = labels.last, tld.utf8.count >= 2, tld.utf8.contains(where: { $0 >= 97 && $0 <= 122 }) else { return false }
        return host != "localhost" && !host.hasSuffix(".localhost") && !host.hasSuffix(".local")
    }

    static func parseCanonicalIPv4(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(4)
        for part in parts {
            let utf8 = part.utf8
            guard !utf8.isEmpty, utf8.count <= 3,
                  !(utf8.count > 1 && utf8.first == UInt8(ascii: "0")),
                  utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let value = UInt8(part) else { return nil }
            bytes.append(value)
        }
        return bytes
    }

    static func parseIPv6(_ host: String) -> [UInt8]? {
        guard !host.isEmpty, !host.contains("%") else { return nil }
        var compression: Range<String.Index>?
        if let first = host.range(of: "::") {
            if host[first.upperBound...].range(of: "::") != nil { return nil }
            compression = first
        }
        let headPart = compression.map { String(host[..<$0.lowerBound]) } ?? host
        let tailPart = compression.map { String(host[$0.upperBound...]) } ?? ""
        var headGroups = headPart.isEmpty ? [] : headPart.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var tailGroups = tailPart.isEmpty ? [] : tailPart.split(separator: ":", omittingEmptySubsequences: false).map(String.init)

        var ipv4Tail: [UInt8]?
        if let last = tailGroups.last, last.contains(".") {
            guard let parsed = parseCanonicalIPv4(last) else { return nil }
            ipv4Tail = parsed; tailGroups.removeLast()
        } else if compression == nil, let last = headGroups.last, last.contains(".") {
            guard let parsed = parseCanonicalIPv4(last) else { return nil }
            ipv4Tail = parsed; headGroups.removeLast()
        }

        var headWords: [UInt16] = [], tailWords: [UInt16] = []
        for group in headGroups { guard let word = parseHexGroup(group) else { return nil }; headWords.append(word) }
        for group in tailGroups { guard let word = parseHexGroup(group) else { return nil }; tailWords.append(word) }
        if let ipv4Tail {
            tailWords.append((UInt16(ipv4Tail[0]) << 8) | UInt16(ipv4Tail[1]))
            tailWords.append((UInt16(ipv4Tail[2]) << 8) | UInt16(ipv4Tail[3]))
        }

        let total = headWords.count + tailWords.count
        let words: [UInt16]
        if compression == nil {
            guard total == 8 else { return nil }
            words = headWords + tailWords
        } else {
            guard total < 8 else { return nil }
            words = headWords + Array(repeating: 0, count: 8 - total) + tailWords
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        for word in words { bytes.append(UInt8(word >> 8)); bytes.append(UInt8(word & 0xff)) }
        return bytes
    }

    private static func parseHexGroup(_ group: String) -> UInt16? {
        let utf8 = group.utf8
        guard !utf8.isEmpty, utf8.count <= 4 else { return nil }
        var value: UInt16 = 0
        for byte in utf8 {
            let nibble: UInt16
            if byte >= 48 && byte <= 57 { nibble = UInt16(byte - 48) }
            else if byte >= 97 && byte <= 102 { nibble = UInt16(byte - 87) }
            else if byte >= 65 && byte <= 70 { nibble = UInt16(byte - 55) }
            else { return nil }
            value = (value << 4) | nibble
        }
        return value
    }

    static func isPublicIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let a = bytes[0], b = bytes[1]
        if a == 0 || a == 10 || a == 127 || a >= 224 { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (b & 0xf0) == 16 { return false }
        if a == 192 && b == 168 { return false }
        if a == 100 && (b & 0xc0) == 64 { return false }
        return true
    }

    static func isPublicIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes.allSatisfy({ $0 == 0 }) || bytes == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1] { return false }
        if bytes[0] == 0xff || (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) || (bytes[0] & 0xfe) == 0xfc { return false }
        let prefix = Array(bytes.prefix(12))
        if prefix == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff]
            || prefix == [0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 0, 0]
            || prefix == [0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]
            || prefix.allSatisfy({ $0 == 0 }) {
            return isPublicIPv4(Array(bytes.suffix(4)))
        }
        return true
    }
}
