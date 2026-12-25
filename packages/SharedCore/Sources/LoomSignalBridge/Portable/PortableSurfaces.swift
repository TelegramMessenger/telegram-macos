import Foundation
import LoomCore
import LoomUI
import PlatformServices

final class PortableSurface: LoomSizedLayer, SpriteSurface {
    private let layer = SimpleLayer(), picture = SimpleLayer()
    private var lastOpacity: Float = 1, fade: LoomTween?

    init(onResize: @escaping (CGSize) -> Void) {
        layer.addSublayer(picture)
        super.init(layer, resize: onResize)
    }

    var boundsSize: CGSize { layer.bounds.size }
    func updateDrawableSize(scale: CGFloat) { picture.contentsScale = scale }
    func show(_ image: LoomPixelImage?, in frame: CGRect) { withoutLayerActions { (picture.contents, picture.frame) = (image, frame) } }
    func setOpacity(_ value: Float) { (lastOpacity, picture.opacity) = (picture.opacity, fade == nil ? value : picture.opacity) }
    func setHidden(_ hidden: Bool) { picture.isHidden = hidden }
    func setBackdropImage(_ image: LoomPixelImage, scale: CGFloat) { (layer.contentsScale, layer.contents) = (scale, image) }
    func fadeOut(duration: Double, key: String, reduceMotion: Bool) {
        guard !reduceMotion, lastOpacity > 0 else { return }
        fade = LoomTween(duration: duration, from: CGFloat(lastOpacity), to: 0, curve: .timing("linear"), update: { [picture] in picture.opacity = Float($0) }, completion: { [weak self] in self?.fade = nil })
    }

    func cancelFade(key: String) { if fade != nil { (fade, picture.opacity) = (nil, 0) } }
    func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint { (other as? PortableSurface).map { layer.convert(point, to: $0.layer) } ?? point }
}

final class RainPainter: TexturePainter {
    static let queue = DispatchQueue(label: "org.telegram.texture-effect", qos: .userInteractive)
    private let rain: MatrixRain
    let layer = SimpleLayer()
    let maxFps = 30.0

    init(_ rain: MatrixRain) { self.rain = rain }

    convenience init?(vertex: String, fragment: String, images: [String]) {
        let pictures = images.compactMap { name in
            Bundle.main.url(forResource: name, withExtension: nil).flatMap { try? Data(contentsOf: $0) }.flatMap { LoomPictureBackends.current?.image(from: $0, size: nil, scale: 1) }
        }
        guard vertex == "matrixVertex", fragment == "matrixFragment", images.count == 2, pictures.count == 2, let rain = MatrixRain(symbols: pictures[0], noise: pictures[1]) else { return nil }
        self.init(rain)
    }

    var isSeen: Bool {
        guard let host = layer.hostView, let window = host.window, let parent = host.superview else { return true }
        return window.isVisible && !host.isHidden && parent.visibleRect.intersects(host.frame)
    }

    func paint(_ frame: TextureEffectFrame, done: @escaping (Bool) -> Void) {
        Self.queue.async { [weak self, rain] in
            let image = rain.image(width: Int(frame.width), height: Int(frame.height), time: frame.time)
            DispatchQueue.main.async {
                image.map { self?.layer.contents = $0 }
                done(image != nil)
            }
        }
    }
}

final class PortablePageStrip: PageStrip {
    private weak var host: LoomHostView?
    private weak var source: PageStripSource?
    private var cacheLimit = 0
    private var cachedPages: [String: HostedPage] = [:]
    private var cacheOrder: [String] = []
    private var currentIdentifier: String?
    public private(set) var selectedPage: HostedPage?
    public var arrangedObjects: [Any] = [] {
        didSet {
            if arrangedObjects.isEmpty {
                clearSelection()
            } else if !arrangedObjects.indices.contains(selectedIndex) {
                selectedIndex = max(0, min(selectedIndex, arrangedObjects.count - 1))
            } else {
                showSelected(notify: false)
            }
        }
    }
    public var selectedIndex = 0 {
        didSet {
            guard arrangedObjects.indices.contains(selectedIndex) else {
                clearSelection()
                return
            }
            showSelected(notify: selectedIndex != oldValue)
        }
    }

    func install(in host: LoomHost, source: PageStripSource, cacheLimit: Int) {
        self.host = host.hostView
        self.source = source
        self.cacheLimit = max(0, cacheLimit)
    }

    func invalidatePage(_ identifier: String) {
        cachedPages.removeValue(forKey: identifier)
        cacheOrder.removeAll { $0 == identifier }
    }

    func animateSelection(to index: Int) {
        guard let source else {
            selectedIndex = index
            return
        }
        source.pageTransitionBegan()
        selectedIndex = index
        source.pageTransitionEnded()
    }

    func completeTransition() {}

    private func clearSelection() {
        removeCurrentView()
        currentIdentifier = nil
        selectedPage = nil
    }

    private func removeCurrentView() {
        selectedPage?.pageHost.hostView?.removeFromSuperview()
    }

    private func showSelected(notify: Bool) {
        guard let source, arrangedObjects.indices.contains(selectedIndex) else { return }
        let object = arrangedObjects[selectedIndex]
        let identifier = source.pageIdentifier(for: object)
        let page: HostedPage
        if let existing = cachedPages[identifier] {
            page = existing
            touch(identifier)
        } else {
            page = source.makePage(for: identifier)
            store(page, for: identifier)
        }
        if currentIdentifier != identifier || selectedPage !== page {
            removeCurrentView()
            if let host, let view = page.pageHost.hostView {
                view.frame = source.pageFrame(for: object)
                host.addSubview(view)
            }
            currentIdentifier = identifier
            selectedPage = page
        } else if let view = page.pageHost.hostView {
            view.frame = source.pageFrame(for: object)
        }
        source.prepare(page, for: object)
        if notify {
            source.pageSelectionChanged(to: selectedIndex)
        }
    }

    private func touch(_ identifier: String) {
        cacheOrder.removeAll { $0 == identifier }
        cacheOrder.append(identifier)
    }

    private func store(_ page: HostedPage, for identifier: String) {
        cachedPages[identifier] = page
        touch(identifier)
        guard cacheLimit > 0 else { return }
        while cacheOrder.count > cacheLimit, let index = cacheOrder.firstIndex(where: { $0 != identifier }) {
            let evicted = cacheOrder.remove(at: index)
            cachedPages.removeValue(forKey: evicted)
        }
    }
}

public extension PopupWindow where Self: PortableWindow {
    func fill(with panel: LoomMenuPanel, named name: String) {
        self.name = name
        panel.frame = root.bounds
        root.addSubview(panel)
    }
}
