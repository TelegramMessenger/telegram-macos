import Foundation

public protocol PlatformWebViewConfiguration: AnyObject {
    func enableLockdown(ephemeral: Bool)
}

public struct PlatformPaymentNavigation {
    public let url: URL?
    public let isLinkActivation: Bool

    public init(url: URL?, isLinkActivation: Bool) {
        self.url = url
        self.isLinkActivation = isLinkActivation
    }
}

public struct PlatformPaymentPageSetup {
    public var isInspectable = false
    public var script: String?
    public var messageName: String?
    public var configure: (PlatformWebViewConfiguration) -> Void = { _ in }
    public var received: (_ body: Any, _ isMainFrame: Bool) -> Void = { _, _ in }
    public var decide: (PlatformPaymentNavigation, @escaping (_ allowed: Bool) -> Void) -> Void = { $1(true) }

    public init() {}
}

public protocol PlatformPaymentPage: AnyObject {
    var host: PlatformHost { get }
    func load(_ url: URL)
    func close()
}

public extension PlatformApplication {
    func restrictImageFormats(to types: [String]) -> Bool { false }
}
