import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TGUIKit

struct GalleryNavigationVisibility: Equatable {
    static let edge: CGFloat = 80

    let prev: Bool
    let next: Bool

    init(pointerX: CGFloat, width: CGFloat, hasPrev: Bool, hasNext: Bool) {
        prev = pointerX <= Self.edge && hasPrev
        next = pointerX >= width - Self.edge && hasNext
    }
}

struct GalleryNavigationState: Equatable {
    var hasPrev = false
    var hasNext = false
    var showPrev = false
    var showNext = false

    func value(animated: Bool, prevSize: CGSize, nextSize: CGSize) -> Value {
        .record([
            "prev": .bool(hasPrev),
            "next": .bool(hasNext),
            "showPrev": .bool(showPrev),
            "showNext": .bool(showNext),
            "animated": .bool(animated),
            "prevWidth": .double(Double(prevSize.width)),
            "prevHeight": .double(Double(prevSize.height)),
            "nextWidth": .double(Double(nextSize.width)),
            "nextHeight": .double(Double(nextSize.height)),
        ])
    }
}

private final class GalleryNavigationImages: LoomImageSource {
    func handles(_ name: String) -> Bool {
        name == "galleryNavigation:prev" || name == "galleryNavigation:next"
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name) else { return nil }
        update(name == "galleryNavigation:prev" ? theme.icons.galleryPrev : theme.icons.galleryNext, false)
        return nil
    }
}

final class GalleryNavigationArrows {
    private let screen: LoomEmbeddedScreen
    private var state = GalleryNavigationState()
    var view: NSView { screen.view }
    var onPrev: (() -> Void)?
    var onNext: (() -> Void)?

    init?(context: any AccountContextProtocol, frame: CGRect) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.navigation", bundle: .module), environment: environment, account: context, frame: frame, images: GalleryNavigationImages(), prefetchImages: false, rendersInitially: false) else {
            return nil
        }
        self.screen = screen
        screen.view.passesThroughUnpainted = true
        screen.view.autoresizingMask = [.width, .height]
        screen.onEvent = { [weak self] event, _ in
            switch event {
            case "prev":
                self?.onPrev?()
            case "next":
                self?.onNext?()
            default:
                break
            }
        }
        push(animated: false)
    }

    func reset() {
        apply(GalleryNavigationState(hasPrev: state.hasPrev, hasNext: state.hasNext), animated: false)
    }

    func update(hasPrev: Bool, hasNext: Bool, showPrev: Bool, showNext: Bool, animated: Bool) {
        apply(GalleryNavigationState(hasPrev: hasPrev, hasNext: hasNext, showPrev: showPrev, showNext: showNext), animated: animated)
    }

    func updateAvailability(hasPrev: Bool, hasNext: Bool) {
        var next = state
        next.hasPrev = hasPrev
        next.hasNext = hasNext
        apply(next, animated: false)
    }

    private func apply(_ next: GalleryNavigationState, animated: Bool) {
        guard next != state else { return }
        state = next
        push(animated: animated)
    }

    private func push(animated: Bool) {
        screen.view.runtime.set("arrows", state.value(animated: animated, prevSize: theme.icons.galleryPrev.backingSize, nextSize: theme.icons.galleryNext.backingSize))
        screen.view.updateNow()
    }
}
