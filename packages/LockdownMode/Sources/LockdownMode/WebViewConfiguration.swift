import WebKit

public extension WKWebViewConfiguration {
    private static let appLifetimeProcessPool = WKProcessPool()

    static func sharingAppLifetimeProcessPool() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.processPool = appLifetimeProcessPool
        return configuration
    }
}
