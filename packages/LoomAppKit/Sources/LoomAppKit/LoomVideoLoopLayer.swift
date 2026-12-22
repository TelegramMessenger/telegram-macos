import AppKit
import LoomCore
import LoomUI
import PlatformMac

public final class LoomVideoLoopLayer: LoomHostedLayer {
    public let layer: CALayer
    public let playsMedia = true
    private let loop: PlatformVideoLoop
    private let window: () -> AnyObject?
    private let elementIsInViewport: (Element) -> Bool
    private var isInViewport: () -> Bool = { false }
    private var playable = true
    private lazy var windowWatch = PlatformWindowWatch([.focus]) { [weak self] _ in self?.refresh() }

    public convenience init?(_ loop: PlatformVideoLoop, window: @escaping () -> AnyObject?, isInViewport: @escaping (Element) -> Bool) {
        guard let native = loop as? MacVideoLoop else { return nil }
        self.init(loop, layer: native.layer, window: window, isInViewport: isInViewport)
    }

    init(_ loop: PlatformVideoLoop, layer: CALayer, window: @escaping () -> AnyObject?, isInViewport: @escaping (Element) -> Bool) {
        self.loop = loop
        self.layer = layer
        self.window = window
        elementIsInViewport = isInViewport
    }

    deinit { loop.pause() }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        show { [weak element, elementIsInViewport] in element.map(elementIsInViewport) == true }
    }

    public func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        refresh()
    }

    func show(isInViewport: @escaping () -> Bool) {
        self.isInViewport = isInViewport
        refresh()
    }

    private func refresh() {
        windowWatch.watch(window())
        if playable, windowWatch.state.isKey, isInViewport() {
            loop.play()
        } else {
            loop.pause()
        }
    }
}
