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
    private var isSeen = true, isLooking = false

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

    var isShown: Bool {
        if Thread.isMainThread { return look() }
        let (isSeen, isFirst) = lock.withLock { () -> (Bool, Bool) in
            defer { isLooking = isLooking || !self.isSeen }
            return (self.isSeen, !self.isSeen && !isLooking)
        }
        if isFirst { DispatchQueue.main.async { [weak self] in _ = self?.look() } }
        return isSeen
    }

    override func hierarchyDidChange() {
        super.hierarchyDidChange()
        _ = look()
    }

    private func look() -> Bool {
        let isSeen = isOnScreen
        lock.withLock { (self.isSeen, isLooking) = (isSeen, false) }
        return isSeen
    }

    private var isOnScreen: Bool {
        let layers = Array(sequence(first: self as SimpleLayer, next: \.superlayer))
        guard isInHierarchy, let view = hostView, let root = layers.last, !layers.contains(where: \.isHidden) else { return false }
        guard let window = view.window else { return true }
        guard window.isVisible, window.isOccluded != true else { return false }
        let start: CGPoint = view is LoomLayerView ? root.frame.origin : .zero, one = convert(CGPoint.zero, to: root), other = convert(CGPoint(x: bounds.width, y: bounds.height), to: root)
        let frame = CGRect(x: start.x + min(one.x, other.x), y: start.y + min(one.y, other.y), width: bounds.width, height: bounds.height)
        return !frame.isEmpty && !frame.intersection(view.visibleRect).isEmpty
    }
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
            _ = self.look()
        }
    }
}
