import PlatformServices
import Foundation
import LoomCore
import LoomUI
import TelegramTheme

final class DatabaseUpgradeImages: LoomImageSource {
    static let iconName = "app.icon"
    func handles(_ name: String) -> Bool { name == DatabaseUpgradeImages.iconName }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let side = size.width > 0 ? size.width : 84
        let icon = handles(name) ? Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: side * scale, height: side * scale))?.cgImage : nil
        update(icon.map { LoomImage($0, size: CGSize(width: side, height: side)).precomposed(scale: scale) }, false)
        return nil
    }
}

public final class DatabaseUpgradeOverlay {
    private static let removalFallback: TimeInterval = 0.8
    private static var shown: [DatabaseUpgradeOverlay] = []
    private let screen: LoomEmbeddedScreen
    private(set) public var isDismissing = false

    public static func existing(in window: PlatformWindow?) -> DatabaseUpgradeOverlay? {
        guard let window else { return nil }
        return shown.first { $0.screen.platformView.window === window }
    }

    public static func update(_ progress: Float, upgrading: Bool, in window: PlatformWindow) {
        if upgrading { show(progress, in: window) } else { existing(in: window)?.dismiss() }
    }

    public static func show(_ progress: Float, in window: PlatformWindow, behindContent: Bool = false) {
        let running = shown.first { $0.screen.platformView.window === window && !$0.isDismissing }
        let overlay = running ?? DatabaseUpgradeOverlay(size: window.contentHost?.bounds.size ?? .zero)
        overlay?.setProgress(progress)
        if running == nil { overlay?.show(in: window, behindContent: behindContent) }
    }

    public init?(size: CGSize) {
        let source = LoomScreenSource.bundled(id: "passcode.database-upgrade", bundle: .module)
        guard let environment = InputDataUIHooks.loomEnvironment(theme),
              let screen = LoomEmbeddedScreen(source, environment: environment, account: nil, frame: CGRect(origin: .zero, size: size), images: DatabaseUpgradeImages(), prefetchImages: false, mountsPlatformView: true) else {
            return nil
        }
        self.screen = screen
        screen.platformView.autoresizingMask = [.width, .height]
        screen.onEvent = { [weak self] name, _ in if name == "dismissed" { self?.remove() } }
    }
    public func show(in window: PlatformWindow, behindContent: Bool = false) {
        guard let content = window.contentHost else { return }
        content.attachSlot(screen.platformView, below: behindContent ? content.subhosts.first : nil)
        if !DatabaseUpgradeOverlay.shown.contains(where: { $0 === self }) { DatabaseUpgradeOverlay.shown.append(self) }
    }

    public func setProgress(_ progress: Float) { screen.handle("advance", [.double(Double(progress))]) }

    public func dismiss() {
        if isDismissing { return }
        isDismissing = true
        setProgress(1)
        guard screen.platformView.window != nil, screen.handle("dismiss") else { return remove() }
        DispatchQueue.main.asyncAfter(deadline: .now() + DatabaseUpgradeOverlay.removalFallback) { [weak self] in self?.remove() }
    }
    private func remove() {
        screen.platformView.removeFromSuperview()
        DatabaseUpgradeOverlay.shown.removeAll { $0 === self }
    }
}
