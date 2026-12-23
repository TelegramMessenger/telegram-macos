import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

final class GalleryNavigationArrows {
    private let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var onPrev: (() -> Void)?
    var onNext: (() -> Void)?

    init?(context: any AccountContextProtocol, frame: CGRect) {
        let images = GalleryChromeImages([
            "galleryNavigation:prev": { theme.icons[.galleryPrev] },
            "galleryNavigation:next": { theme.icons[.galleryNext] },
        ])
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.navigation", bundle: .module), environment: environment, account: context, frame: frame, images: images, prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.view.passesThroughUnpainted = true
        screen.view.autoresizingMask = [.width, .height]
        screen.onEvent = { [weak self] event, _ in
            if event == "prev" {
                self?.onPrev?()
            } else if event == "next" {
                self?.onNext?()
            }
        }
        let prevSize = theme.icons[.galleryPrev].backingSize
        let nextSize = theme.icons[.galleryNext].backingSize
        send("imageSizes", [prevSize.width, prevSize.height, nextSize.width, nextSize.height].map { .double(Double($0)) })
    }

    func reset() {
        send("reset")
    }

    func update(pointerX: CGFloat, width: CGFloat, hasPrev: Bool, hasNext: Bool, animated: Bool) {
        send("pointer", [.double(Double(pointerX)), .double(Double(width)), .bool(hasPrev), .bool(hasNext), .bool(animated)])
    }

    func updateAvailability(hasPrev: Bool, hasNext: Bool) {
        send("availability", [.bool(hasPrev), .bool(hasNext)])
    }

    private func send(_ event: String, _ arguments: [Value] = []) {
        screen.view.runtime.handle(event, arguments)
        if screen.view.runtime.hasPendingChanges { screen.view.updateNow() }
    }
}
