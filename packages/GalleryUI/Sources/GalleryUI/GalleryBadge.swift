import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

class GalleryBadge {
    let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var onActivate: (() -> Void)?

    init?(context: any AccountContextProtocol, id: String, event: String,
          size: CGSize = CGSize(width: 200, height: 30), images: LoomImageSource? = nil,
          automaticallyUpdatesAppearance: Bool = true, rendersInitially: Bool = true, text: LoomHostText? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: id, bundle: .module), environment: environment, account: context,
                                              frame: CGRect(origin: .zero, size: size), images: images,
                                              automaticallyUpdatesAppearance: automaticallyUpdatesAppearance, prefetchImages: false,
                                              rendersInitially: rendersInitially, hostTextRegistry: text) else { return nil }
        self.screen = screen
        screen.onEvent = { [weak self] name, _ in
            if name == event { self?.onActivate?() }
        }
    }

    func leave() {
        screen.onEvent = { [self] name, _ in
            guard name == "left" else { return }
            view.removeFromSuperview()
            screen.onEvent = nil
        }
        screen.handle("leave")
    }

    func fitContent() {
        let size = LoomMenuLayout.naturalSize(screen.view)
        if view.frame.size != size { view.setFrameSize(size) }
        screen.view.updateNow()
    }
}

final class GalleryChromeImages: LoomImageSource {
    private let images: [String: () -> LoomPixelImage]

    init(_ images: [String: () -> LoomPixelImage]) { self.images = images }

    func handles(_ name: String) -> Bool { images[name] != nil }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = images[name] { update(image(), false) }
        return nil
    }
}
