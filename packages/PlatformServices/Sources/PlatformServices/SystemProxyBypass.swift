import Foundation
import TelegramRust

package enum SystemProxyBypass {
    package enum Style: Sendable {
        case environment
        case windows
    }

    package static func matches(_ target: SystemProxyTarget, list: String?, style: Style) -> Bool {
        guard let list, !list.isEmpty else { return false }
        let port = target.port ?? 0
        var req: [UInt8] = [style == .windows ? 1 : 0, target.port != nil ? 1 : 0, UInt8(truncatingIfNeeded: port), UInt8(truncatingIfNeeded: port >> 8)]
        req.reserveCapacity(16 + target.scheme.utf8.count + target.host.utf8.count + list.utf8.count)
        appendString(target.scheme, to: &req)
        appendString(target.host, to: &req)
        appendString(list, to: &req)
        var out: [UInt8] = [0]
        return telegram_proxy_rules_check(3, req, req.count, &out, 1) == TELEGRAM_RUST_DONE && out[0] == 1
    }

    private static func appendString(_ value: String, to bytes: inout [UInt8]) {
        let len = UInt32(value.utf8.count)
        bytes.append(contentsOf: [UInt8(truncatingIfNeeded: len), UInt8(truncatingIfNeeded: len >> 8), UInt8(truncatingIfNeeded: len >> 16), UInt8(truncatingIfNeeded: len >> 24)])
        bytes.append(contentsOf: value.utf8)
    }
}
