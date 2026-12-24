import Foundation
import PlatformServices

public final class WindowsWebViews: PlatformWebViews {
    private static let schemes: Set<String> = ["http", "https", "file", "about", "data", "blob", "javascript", "ws", "wss"]
    private let host: WindowsWebHost

    public init(host: WindowsWebHost) { self.host = host }

    public func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
        let view = WindowsWebView(setup, handler)
        if !setup.isLockedDown { view.page = host.open(WindowsWebOptions(setup), client: view) }
        return view
    }

    public func canLoad(scheme: String) -> Bool { Self.schemes.contains(scheme.lowercased()) }
    public func clearCache() { host.clearCache() }
}

extension WindowsWebOptions {
    init(_ setup: PlatformWebViewSetup) {
        if case let .profile(id) = setup.store { profile = id.uuidString.lowercased() } else { profile = nil }
        isPrivate = setup.store == .ephemeral
        (isInspectable, isTransparent) = (setup.isInspectable, setup.isTransparent)
        scripts = [WindowsWebScripts.bridge(setup.messageName)] + setup.scripts.map(WindowsWebScripts.wrapped)
        schemes = setup.loaders.keys.map { $0.lowercased() }.sorted()
    }
}

extension PlatformWebLoadError {
    init(windowsStatus: Int32?) {
        switch windowsStatus {
        case 13: self = .hostNotFound
        case 14: self = .cancelled
        default: self = .other
        }
    }
}
