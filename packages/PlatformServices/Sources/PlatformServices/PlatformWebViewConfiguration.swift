import Foundation

public protocol PlatformWebViewConfiguration: AnyObject {
    func enableLockdown(ephemeral: Bool)
}

public struct PlatformPaymentPageSetup {
    public var isInspectable = false
    public var script: String?
    public var messageName: String?
    public var configure: (PlatformWebViewConfiguration) -> Void = { _ in }
    public var received: (_ body: Any, _ isMainFrame: Bool) -> Void = { _, _ in }
    public var decide: (PlatformWebNavigation, @escaping (_ allowed: Bool) -> Void) -> Void = { $1(true) }

    public init() {}
}

public protocol PlatformPaymentPage: AnyObject {
    var host: PlatformHost { get }
    func load(_ url: URL)
    func close()
}

public extension PlatformApplication {
    func restrictImageFormats(to types: [String]) -> Bool { true }
}

public struct PlatformWebNavigation {
    public let url: URL?
    public let isLink: Bool
    public let window: PlatformWindow?

    public init(url: URL?, isLink: Bool, window: PlatformWindow?) {
        (self.url, self.isLink, self.window) = (url, isLink, window)
    }
}

public protocol PlatformWebEmbedPage: AnyObject {
    var host: PlatformHost { get }
}

public struct PlatformWebEmbed {
    public let url: String?, html: String?, referrer: String?
    public let scrolls: Bool
    public let restrict: (PlatformWebViewConfiguration) -> Void
    public let decide: (PlatformWebNavigation, @escaping (Bool) -> Void) -> Void
    public let receive: (_ event: String, _ data: String) -> Void

    public init(url: String?, html: String?, site: String, scrolls: Bool, restrict: @escaping (PlatformWebViewConfiguration) -> Void,
                decide: @escaping (PlatformWebNavigation, @escaping (Bool) -> Void) -> Void, receive: @escaping (String, String) -> Void) {
        let site = URL(string: site), scheme = site?.scheme?.lowercased() ?? ""
        referrer = ["http", "https"].contains(scheme) ? site?.host.map { "\(scheme)://\($0)" } : nil
        (self.url, self.html, self.scrolls, self.restrict, self.decide, self.receive) = (url, html, scrolls, restrict, decide, receive)
    }
}
