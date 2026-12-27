import Foundation

package enum MiniAppMediaURLPolicy {
    package static func isAllowed(_ urlString: String) -> Bool {
        var r = miniAppCall(19) { $0.str(urlString) }; return r?.bool() ?? false
    }

    static func parseIPv6(_ host: String) -> [UInt8]? {
        guard var r = miniAppCall(21, { $0.str(host) }), r.u8() == 1, r.bytes.count == 17 else { return nil }
        return Array(r.bytes[1 ..< 17])
    }
}
