import PlatformMac
import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme

final class DatabaseUpgradeImages: LoomImageSource {
    static let iconName = "app.icon"
    private static let defaultSize = CGSize(width: 84, height: 84)
    private var rendered: CGImage?
    func handles(_ name: String) -> Bool { name == DatabaseUpgradeImages.iconName }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(name == DatabaseUpgradeImages.iconName ? icon(size: size, scale: scale) : nil, false)
        return nil
    }
    private func icon(size: CGSize, scale: CGFloat) -> CGImage? {
        let target = size.width > 0 && size.height > 0 ? size : DatabaseUpgradeImages.defaultSize
        let factor = max(1, scale), width = max(1, Int((target.width * factor).rounded()))
        let height = max(1, Int((target.height * factor).rounded()))
        if let rendered, rendered.width == width, rendered.height == height { return rendered }
        guard let source = Platform.current.application.icon?.nativeImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        source.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        rendered = image
        return image
    }
}

public final class DatabaseUpgradeOverlay {
    private static let removalFallback: TimeInterval = 0.8
    private static var shown: [DatabaseUpgradeOverlay] = []
    private let screen: LoomEmbeddedScreen
    private var backingObserver: NSObjectProtocol?
    private(set) public var isDismissing = false

    public static func existing(in window: NSWindow?) -> DatabaseUpgradeOverlay? {
        guard let window else { return nil }
        return shown.first { $0.screen.view.window === window }
    }

    public init?(size: NSSize) {
        let source = LoomScreenSource.bundled(id: "passcode.database-upgrade", bundle: .module)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
              let screen = LoomEmbeddedScreen(source, environment: environment, account: nil, frame: NSRect(origin: .zero, size: size), images: DatabaseUpgradeImages(), prefetchImages: false) else {
            return nil
        }
        self.screen = screen
        screen.view.autoresizingMask = [.width, .height]
        screen.onEvent = { [weak self] name, _ in if name == "dismissed" { self?.remove() } }
    }
    deinit { if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) } }
    public func show(in window: NSWindow, behindContent: Bool = false) {
        guard let content = window.contentView else { return }
        content.addSubview(screen.view, positioned: behindContent ? .below : .above, relativeTo: behindContent ? content.subviews.first : nil)
        if !DatabaseUpgradeOverlay.shown.contains(where: { $0 === self }) { DatabaseUpgradeOverlay.shown.append(self) }
        if let backingObserver { NotificationCenter.default.removeObserver(backingObserver) }
        backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak self] _ in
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
