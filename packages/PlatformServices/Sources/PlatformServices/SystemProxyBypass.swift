import Foundation

package enum SystemProxyBypass {
    package enum Style: Sendable {
        case environment
        case windows
    }

    package static func matches(_ target: SystemProxyTarget, list: String?, style: Style) -> Bool {
        guard let list, !list.isEmpty else { return false }
        let delimiter: Character = style == .environment ? "," : ";"
        let host = target.name
        let hostIP = IPAddressText.bytes(host)
        return list.split(whereSeparator: { $0 == delimiter || $0.isWhitespace }).contains {
            matchesRule($0, target: target, host: host, hostIP: hostIP, style: style)
        }
    }

    private static func matchesRule(
        _ token: Substring,
        target: SystemProxyTarget,
        host: String,
        hostIP: [UInt8]?,
        style: Style
    ) -> Bool {
        var rule = style == .windows ? token.lowercased() : String(token)
        switch style {
        case .environment:
            if rule == "*" { return true }
        case .windows:
            if rule == "<local>" {
                return host.contains(":") ? hostIP == IPAddressText.loopback6 : !host.contains(".")
            }
            if let mark = rule.range(of: "://") {
                guard target.scheme == rule[..<mark.lowerBound] else { return false }
                rule = String(rule[mark.upperBound...])
            }
            if let slash = rule.firstIndex(of: "/") { rule = String(rule[..<slash]) }
        }
        guard let parsed = splitHostAndPort(rule, style: style) else { return false }
        if let port = parsed.port, target.port != port { return false }
        var ruleHost = parsed.host
        if (!parsed.bracketed || style == .windows), ruleHost.hasSuffix(".") { ruleHost.removeLast() }
        guard !ruleHost.isEmpty else { return false }
        if let address = IPAddressText.bytes(ruleHost) { return hostIP == address }
        switch style {
        case .environment:
            if parsed.bracketed { return false }
            if ruleHost.contains("/") {
                guard let (network, prefix) = IPAddressText.cidr(ruleHost), let hostIP else { return false }
                return IPAddressText.matches(hostIP, network: network, prefix: prefix)
            }
            guard !ruleHost.contains(where: { ":[]@,".contains($0) }) else { return false }
            if ruleHost.hasPrefix(".") { ruleHost.removeFirst() }
            guard !ruleHost.isEmpty, !ruleHost.hasPrefix("."), hostIP == nil else { return false }
            let name = ruleHost.lowercased()
            return host == name || host.hasSuffix("." + name)
        case .windows:
            if ruleHost.hasPrefix(".") { return host.hasSuffix(ruleHost) }
            if ruleHost.contains("*") || ruleHost.contains("?") { return wildcardMatch(ruleHost, host) }
            return host == ruleHost
        }
    }

    private static func splitHostAndPort(_ text: String, style: Style) -> (host: String, port: UInt16?, bracketed: Bool)? {
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            let inside = String(text[text.index(after: text.startIndex)..<close])
            let tail = text[text.index(after: close)...]
            if tail.isEmpty { return (inside, nil, true) }
            guard tail.hasPrefix(":"), let port = UInt16(portText: tail.dropFirst()) else { return nil }
            return (inside, port, true)
        }
        switch style {
        case .environment:
            var dotted = text
            if dotted.hasSuffix(".") { dotted.removeLast() }
            if (dotted.contains("/") && IPAddressText.cidr(dotted) != nil) || IPAddressText.bytes(dotted) != nil {
                return (dotted, nil, false)
            }
            if let colon = text.lastIndex(of: ":") {
                guard let port = UInt16(portText: text[colon...].dropFirst()) else { return nil }
                let base = String(text[..<colon])
                if base.contains(":") && !base.contains("/") && IPAddressText.version6(base) != nil { return nil }
                return (base, port, false)
            }
        case .windows:
            if let colon = text.firstIndex(of: ":"), colon == text.lastIndex(of: ":"),
               let port = UInt16(portText: text[colon...].dropFirst()) {
                return (String(text[..<colon]), port, false)
            }
        }
        return (text, nil, false)
    }

    private static func wildcardMatch(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern), t = Array(text)
        var pi = 0, ti = 0, matchIndex = 0
        var starIndex: Int?
        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                (pi, ti) = (pi + 1, ti + 1)
            } else if pi < p.count && p[pi] == "*" {
                (starIndex, matchIndex, pi) = (pi, ti, pi + 1)
            } else if let star = starIndex {
                (pi, matchIndex) = (star + 1, matchIndex + 1)
                ti = matchIndex
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
