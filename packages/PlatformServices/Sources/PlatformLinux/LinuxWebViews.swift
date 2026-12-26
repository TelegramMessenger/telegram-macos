import Foundation
import PlatformServices

public final class LinuxWebViews: PlatformWebViews {
    private let host: LinuxWebHost
    public let opensLockedDownPages = false
    private let deliver: (@escaping () -> Void) -> Void

    public init(host: LinuxWebHost, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        (self.host, self.deliver) = (host, deliver)
    }

    public func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        let view = LinuxWebView(setup, deliver: deliver, handler)
        if !setup.isLockedDown { view.page = host.open(setup, client: view) }
        return view
    }

    public func canLoad(scheme: String) -> Bool { DesktopWebView.canLoad(scheme: scheme) }
    public func clearCache() { host.clearCache() }
}
