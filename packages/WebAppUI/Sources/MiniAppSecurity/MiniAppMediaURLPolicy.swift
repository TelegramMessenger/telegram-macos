import Foundation

package enum MiniAppMediaURLPolicy {
    package static func isAllowed(_ urlString: String) -> Bool {
        var r = miniAppCall(19) { $0.str(urlString) }; return r?.bool() ?? false
    }

    static func parseCanonicalIPv4(_ host: String) -> [UInt8]? {
        guard var r = miniAppCall(20, { $0.str(host) }), r.u8() == 1, r.bytes.count == 5 else { return nil }
        return Array(r.bytes[1 ..< 5])
    }

    static func parseIPv6(_ host: String) -> [UInt8]? {
        guard var r = miniAppCall(21, { $0.str(host) }), r.u8() == 1, r.bytes.count == 17 else { return nil }
        return Array(r.bytes[1 ..< 17])
    }

    static func isPublicIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        var r = miniAppCall(22) { $0.bytes.append(contentsOf: bytes) }; return r?.bool() ?? false
    }

    static func isPublicIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        var r = miniAppCall(23) { $0.bytes.append(contentsOf: bytes) }; return r?.bool() ?? false
    }
}
