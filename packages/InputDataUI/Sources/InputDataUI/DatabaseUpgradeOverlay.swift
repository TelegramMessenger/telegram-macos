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
    private var backingObserver: NSObjectProtocol?
    private(set) public var isDismissing = false

    public static func existing(in window: PlatformWindow?) -> DatabaseUpgradeOverlay? {
        guard let window else { return nil }
        return shown.first { $0.screen.view.window === window }
    }

    public static func update(_ progress: Float, upgrading: Bool, in window: PlatformWindow) {
        if upgrading { show(progress, in: window) } else { existing(in: window)?.dismiss() }
    }

    public static func show(_ progress: Float, in window: PlatformWindow, behindContent: Bool = false) {
        let running = shown.first { $0.screen.view.window === window && !$0.isDismissing }
        let overlay = running ?? DatabaseUpgradeOverlay(size: window.contentHost?.bounds.size ?? .zero)
        overlay?.setProgress(progress)
        if running == nil { overlay?.show(in: window, behindContent: behindContent) }
    }

    public init?(size: CGSize) {
        let source = LoomScreenSource.bundled(id: "passcode.database-upgrade", bundle: .module)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
              let screen = LoomEmbeddedScreen(source, environment: environment, account: nil, frame: CGRect(origin: .zero, size: size), images: DatabaseUpgradeImages(), prefetchImages: false) else {
            return nil
        }
        self.screen = screen
        screen.view.autoresizingMask = [.width, .height]
        screen.onEvent = { [weak self] name, _ in if name == "dismissed" { self?.remove() } }
    }
    deinit { if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) } }
    public func show(in window: PlatformWindow, behindContent: Bool = false) {
        guard let content = window.contentHost else { return }
        content.attachSlot(screen.view, below: behindContent ? content.subhosts.first : nil)
        if !DatabaseUpgradeOverlay.shown.contains(where: { $0 === self }) { DatabaseUpgradeOverlay.shown.append(self) }
        if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) }
        backingObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: window, queue: .main) { [weak self] _ in
            self?.updateTextSmoothing()
        }
        updateTextSmoothing()
    }
    private func updateTextSmoothing() {
        guard let window = screen.view.window else { return }
        screen.view.runtime.set("smoothText", .bool(window.backingScaleFactor == 1))
    }

    public func setProgress(_ progress: Float) {
        let runtime = screen.view.runtime, value = min(1, max(0, progress))
        guard runtime.value(of: "progress")?.asDouble != Double(value) else { return }
        let percent = Int((value * 100).rounded())
        runtime.set("progress", .double(Double(value)))
        if percent > 0, let previous = runtime.value(of: "percent")?.asInt, previous > 0 {
            runtime.animateNextFlush(0.3, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0))
        }
        runtime.set("percent", .int(percent))
    }

    public func dismiss() {
        if isDismissing { return }
        isDismissing = true
        setProgress(1)
        guard screen.view.window != nil, screen.handle("dismiss") else { return remove() }
        DispatchQueue.main.asyncAfter(deadline: .now() + DatabaseUpgradeOverlay.removalFallback) { [weak self] in self?.remove() }
    }
    private func remove() {
        screen.view.removeFromSuperview()
        DatabaseUpgradeOverlay.shown.removeAll { $0 === self }
    }
}
