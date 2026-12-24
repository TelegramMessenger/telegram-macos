import Foundation
import PlatformServices

public final class LinuxWebViews: PlatformWebViews {
    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "blob", "javascript", "ws", "wss"]
    private let host: LinuxWebHost
    private let deliver: (@escaping () -> Void) -> Void

    public init(host: LinuxWebHost, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        (self.host, self.deliver) = (host, deliver)
    }

    public func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        let view = LinuxWebView(setup, deliver: deliver, handler)
        if !setup.isLockedDown { view.page = host.open(setup, client: view) }
        return view
    }

    public func canLoad(scheme: String) -> Bool { Self.schemes.contains(scheme.lowercased()) }
    public func clearCache() { host.clearCache() }
}
