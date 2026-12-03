import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme

final class DatabaseUpgradeImages: LoomImageSource {
    static let iconName = "app.icon"
    private static let defaultSize = CGSize(width: 84, height: 84)
    private var rendered: (width: Int, height: Int, image: CGImage)?

    func handles(_ name: String) -> Bool {
        name == DatabaseUpgradeImages.iconName
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(name == DatabaseUpgradeImages.iconName ? icon(size: size, scale: scale) : nil, false)
        return nil
    }

    private func icon(size: CGSize, scale: CGFloat) -> CGImage? {
        let target = size.width > 0 && size.height > 0 ? size : DatabaseUpgradeImages.defaultSize
        let factor = max(1, scale)
        let width = max(1, Int((target.width * factor).rounded()))
        let height = max(1, Int((target.height * factor).rounded()))
        if let rendered, rendered.width == width, rendered.height == height {
            return rendered.image
        }
        guard let source = NSApp.applicationIconImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        source.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else {
            return nil
        }
        rendered = (width, height, image)
        return image
    }
}

public final class DatabaseUpgradeView: NSView {
    private static let removalFallback: TimeInterval = 0.8

    private let screen: LoomEmbeddedScreen?
    private var displayedProgress: Float = 0
    private var displayedPercent = 0
    private(set) public var isDismissing = false

    public static func existing(in view: NSView?) -> DatabaseUpgradeView? {
        for subview in view?.subviews ?? [] {
            if let upgrade = subview as? DatabaseUpgradeView {
                return upgrade
            }
        }
        return nil
    }

    public override init(frame frameRect: NSRect) {
        let source = LoomScreenSource.bundled(id: "passcode.database-upgrade", bundle: .module)
        screen = InputDataUIHooks.shared.loomEnvironment(theme).flatMap {
            LoomEmbeddedScreen(source, environment: $0, account: nil, frame: NSRect(origin: .zero, size: frameRect.size), images: DatabaseUpgradeImages(), prefetchImages: false)
        }
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        if let screen {
            screen.onEvent = { [weak self] name, _ in
                if name == "dismissed" {
                    self?.removeFromSuperview()
                }
            }
            screen.view.autoresizingMask = [.width, .height]
            addSubview(screen.view)
        } else {
            wantsLayer = true
            layer?.backgroundColor = theme.colors.background.cgColor
        }
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool {
        true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTextSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTextSmoothing()
    }

    private func updateTextSmoothing() {
        guard let window, let runtime = screen?.view.runtime else { return }
        runtime.set("smoothText", .bool(window.backingScaleFactor == 1))
    }

    public func setProgress(_ progress: Float) {
        let value = min(1, max(0, progress))
        let percent = Int((value * 100).rounded())
        guard let runtime = screen?.view.runtime else { return }
        let animated = value > 0 && displayedPercent > 0 && percent > 0
        if displayedProgress != value {
            displayedProgress = value
            runtime.set("progress", .double(Double(value)))
            if animated {
                runtime.animateNextFlush(0.3, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.3, delay: 0))
            }
        }
        if displayedPercent != percent {
            displayedPercent = percent
            runtime.set("percent", .int(percent))
        }
    }

    public func dismiss() {
        if isDismissing {
            return
        }
        isDismissing = true
        setProgress(1)
        guard window != nil, let screen, screen.handle("dismiss") else {
            removeFromSuperview()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + DatabaseUpgradeView.removalFallback) { [weak self] in
            self?.removeFromSuperview()
        }
    }
}
