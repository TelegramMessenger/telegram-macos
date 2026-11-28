import AppKit
import RadialDust

public final class HiddenSpaceRevealTransition {
    private enum State {
        case covering
        case revealing
        case finished
    }

    public static let fullWindowCellSize: CGFloat = 2.5

    private let effect: RadialDustView
    private let cover: NSView
    private var state: State = .covering

    public var isCovering: Bool {
        return self.state == .covering
    }

    public init?(window: NSWindow, origin: NSView) {
        guard let host = window.contentView, origin.window === window else {
            return nil
        }
        let point = NSPoint(x: origin.bounds.midX, y: origin.bounds.midY)
        let effect = RadialDustView(panel: host, host: host, originView: origin, origin: point, cellSize: HiddenSpaceRevealTransition.fullWindowCellSize)
        let cover = HiddenSpaceTransitionCover(frame: host.bounds)
        cover.autoresizingMask = [.width, .height]
        cover.setSnapshot(effect.snapshot)
        host.addSubview(cover, positioned: .below, relativeTo: effect)
        self.effect = effect
        self.cover = cover
    }

    public func reveal(completion: @escaping () -> Void = {}) {
        guard self.state == .covering else {
            return
        }
        self.state = .revealing
        let cover = self.cover
        self.effect.start(backdrop: cover) { [weak self] in
            cover.removeFromSuperview()
            self?.state = .finished
            completion()
        }
    }

    public func cancel() {
        guard self.state != .finished else {
            return
        }
        self.state = .finished
        self.effect.cancel()
        self.cover.removeFromSuperview()
    }
}

private final class HiddenSpaceTransitionCover: NSView {
    private let imageView = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.imageView.wantsLayer = true
        self.imageView.frame = self.bounds
        self.imageView.autoresizingMask = [.width, .height]
        self.imageView.layer?.contentsGravity = .resize
        self.addSubview(self.imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSnapshot(_ image: CGImage?) {
        self.imageView.layer?.contents = image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return self.frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
    }

    override func rightMouseDown(with event: NSEvent) {
    }

    override func scrollWheel(with event: NSEvent) {
    }
}
