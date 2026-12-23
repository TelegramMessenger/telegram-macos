import Foundation; import LoomAppKit; import PlatformServices
import InputDataUI
import SceneEffects
import TelegramContext

public final class HiddenSpaceRevealTransition {
    private enum State {
        case covering
        case revealing
        case finished
    }

    public static let fullWindowCellSize: CGFloat = 2.5

    private let effect: RadialDustView
    private let cover: LoomEmbeddedScreen
    private var state: State = .covering

    public init?(context: any AccountContextProtocol, window: PlatformWindow, origin: PlatformHost) {
        guard let host = (window.contentHost as? LoomHost)?.appKitView, origin.hostWindow === window,
              let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        let point = origin.point(CGPoint(x: origin.bounds.midX, y: origin.bounds.midY), toHost: host)
        let effect = RadialDustView(panel: host, host: host, originView: host, origin: point, cellSize: Self.fullWindowCellSize)
        let snapshot: CGImage? = effect.snapshot
        let images = LoomChainedImageSource(.exact("hidden-space.snapshot"), fallback: nil) { _, _, _, _, update in
            update(snapshot, false)
            return nil
        }
        guard let cover = LoomEmbeddedScreen(.bundled(id: "hiddenchats.revealcover", bundle: .module), environment: environment, account: nil, frame: host.bounds, images: images, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else {
            effect.cancel()
            return nil
        }
        cover.externalScroll = { _ in true }
        cover.view.autoresizingMask = [.width, .height]
        host.addSubview(cover.view)
        cover.view.updateNow()
        self.effect = effect
        self.cover = cover
    }

    public func reveal(completion: @escaping () -> Void = {}) {
        guard self.state == .covering else {
            return
        }
        self.state = .revealing
        let cover = self.cover
        self.effect.start(backdrop: cover.view, firstFrame: {
            cover.handle("particlesStarted")
            cover.view.updateNow()
        }) { [weak self] in
            cover.view.removeFromSuperview()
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
        self.cover.view.removeFromSuperview()
    }
}
