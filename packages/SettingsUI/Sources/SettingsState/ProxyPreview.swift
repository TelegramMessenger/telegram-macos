import Foundation

package enum ProxyType: String {
    case socks5, mtp, web

    package func port(_ text: String) -> Int32 { self == .web ? 443 : Int32(text) ?? 0 }
}

package struct ProxyPreload {
    private var saved: String?
    package private(set) var pending: String?

    package init(_ text: String) { (saved, pending) = (text, text) }
    package mutating func rebind() { pending = saved }
    package mutating func clear() { (saved, pending) = (nil, nil) }
    package mutating func consume() -> String? {
        defer { pending = nil }
        return pending
    }
}

package struct ProxyPreview {
    package static let prefix = "proxyqr:"
    private let key = prefix + UUID().uuidString + ":"
    private var revision = 0
    private var link = ""

    package init() {}

    package mutating func image(for value: String) -> String {
        if value != link {
            link = value
            revision += 1
        }
        return link.isEmpty ? "" : key + String(revision)
    }

    package func link(for name: String) -> String? { !link.isEmpty && name == key + String(revision) ? link : nil }
}
