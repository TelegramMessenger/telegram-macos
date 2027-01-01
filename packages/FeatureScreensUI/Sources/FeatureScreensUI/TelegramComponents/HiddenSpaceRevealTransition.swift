import Foundation
import PlatformServices
import InputDataUI
import LoomApp
import LoomUI
import TelegramContext

public final class HiddenSpaceRevealTransition {
    public typealias Effect = (snapshot: LoomPixelImage?, mount: (any LoomPageView) -> Void, start: (any LoomPageView, @escaping () -> Void, @escaping () -> Void) -> Void, cancel: () -> Void)
    private enum State { case covering, revealing, finished }

    public static var makeEffect: ((PlatformHost, CGPoint, CGFloat) -> Effect?)?
    public static let fullWindowCellSize: CGFloat = 2.5

    private let effect: Effect
    private let cover: LoomEmbeddedScreen
    private var state: State = .covering

    public init?(context: any AccountContextProtocol, window: PlatformWindow, origin: PlatformHost) {
        guard let host = window.contentHost, origin.hostWindow === window,
              let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let point = origin.point(CGPoint(x: origin.bounds.midX, y: origin.bounds.midY), toHost: host)
        guard let effect = Self.makeEffect?(host, point, Self.fullWindowCellSize) else { return nil }
        let snapshot = effect.snapshot
        let images = LoomChainedImageSource(.exact("hidden-space.snapshot"), fallback: nil) { _, _, _, _, update in
            update(snapshot, false)
            return nil
        }
        guard let cover = LoomEmbeddedScreen(.bundled(id: "hiddenchats.revealcover", bundle: .module), environment: environment, account: nil, frame: host.bounds, images: images, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else {
            effect.cancel()
            return nil
        }
        cover.externalScroll = { _ in true }
        effect.mount(cover.platformView)
        cover.platformView.updateNow()
        self.effect = effect
        self.cover = cover
    }

    public func reveal(completion: @escaping () -> Void = {}) {
        guard state == .covering else { return }
        state = .revealing
        effect.start(cover.platformView, { [cover] in
            cover.handle("particlesStarted")
            cover.platformView.updateNow()
        }) { [weak self, cover] in
            cover.platformView.removeFromSuperview()
            self?.state = .finished
            completion()
        }
    }

    public func cancel() {
        guard state != .finished else { return }
        state = .finished
        effect.cancel()
        cover.platformView.removeFromSuperview()
    }
}
