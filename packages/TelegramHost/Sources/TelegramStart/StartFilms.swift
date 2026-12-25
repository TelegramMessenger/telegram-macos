import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices

public enum StartFilms {
    public static func make() -> PlatformFilms {
        Platform.makeCameraSurface = { FilmLayer() }
        return PortableFilms { FilmLayer() }
    }

    public static func shareSurface() -> PlatformShareSurface {
        let view = LoomHostView(), film = FilmLayer()
        film.setAspectFill(false)
        film.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(film)
        return (view, film)
    }
}

final class FilmLayer: SimpleLayer, PlatformVideoSurface {
    private let lock = NSLock()
    private var waiting: LoomPixelImage??

    override init() {
        super.init()
        contentsGravity = .resizeAspectFill
        masksToBounds = true
    }

    func show(_ frame: PlatformVideoFrame) {
        guard let frame = frame.upright else { return }
        present(LoomPixelImage(width: frame.width, height: frame.height, bytesPerRow: frame.width * 4, pixels: frame.pixels(blueFirst: true)))
    }

    func clear() { present(nil) }
    func setAspectFill(_ fill: Bool) { contentsGravity = fill ? .resizeAspectFill : .resizeAspect }

    private func present(_ picture: LoomPixelImage?) {
        let isFirst: Bool = lock.withLock {
            defer { waiting = .some(picture) }
            return waiting == nil
        }
        guard isFirst else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = self.lock.withLock({ () -> LoomPixelImage?? in
                defer { self.waiting = nil }
                return self.waiting
            }) else { return }
            self.contents = next
        }
    }
}
