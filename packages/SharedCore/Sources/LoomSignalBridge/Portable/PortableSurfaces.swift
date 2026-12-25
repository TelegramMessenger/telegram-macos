import Foundation
import LoomCore
import LoomUI
import PlatformServices

final class PortableSurface: LoomSizedLayer, ImageSurface, SpriteSurface {
    private let layer = SimpleLayer()

    init(onResize: @escaping (CGSize) -> Void) {
        super.init(layer, resize: onResize)
    }

    var boundsSize: CGSize { layer.bounds.size }
    func updateDrawableSize(scale: CGFloat) {}
    func setOpacity(_ value: Float) { layer.opacity = value }
    func setHidden(_ hidden: Bool) { layer.isHidden = hidden }
    func setBackdropImage(_ image: LoomPixelImage, scale: CGFloat) { setImage(image, scale: scale) }
    func fadeOut(duration: Double, key: String, reduceMotion: Bool) { layer.opacity = 0 }
    func cancelFade(key: String) { layer.opacity = 1 }
    func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint { (other as? PortableSurface).map { layer.convert(point, to: $0.layer) } ?? point }

    func setImage(_ image: LoomPixelImage?, scale: CGFloat) {
        layer.contentsScale = scale
        layer.contents = image
    }
}

final class PortableTextureEffect: LoomLayerProvider {
    typealias Frame = (Double, Double, Double, Double) -> TextureEffectFrame?
    static let painting = DispatchQueue(label: "org.telegram.texture-effect", qos: .userInteractive)
    private let layer = SimpleLayer()
    private let rain: MatrixRain
    private let frame: Frame
    private let start = ProcessInfo.processInfo.systemUptime
    private var link: LoomFrameLink?
    private var size = CGSize.zero
    private var shown: TextureEffectFrame?
    private var isPainting = false
    var nativeContent: LoomHostLayer { layer }
    var playsMedia: Bool { true }

    init(_ rain: MatrixRain, opacity: Float, frame: @escaping Frame) {
        (self.rain, self.frame) = (rain, frame)
        layer.opacity = opacity
        link = LoomScreenFrames.shared.link(maxFps: 30, paused: true) { [weak self] _ in self?.draw() }
    }

    convenience init?(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping Frame) {
        let pictures = images.compactMap { name in
            Bundle.main.url(forResource: name, withExtension: nil).flatMap { try? Data(contentsOf: $0) }.flatMap { LoomPictureBackends.current?.image(from: $0, size: nil, scale: 1) }
        }
        guard vertex == "matrixVertex", fragment == "matrixFragment", images.count == 2, pictures.count == 2, let rain = MatrixRain(symbols: pictures[0], noise: pictures[1]) else { return nil }
        self.init(rain, opacity: opacity, frame: frame)
    }

    deinit { link?.invalidate() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        self.size = size
        if size.width.isFinite, size.height.isFinite, layer.bounds.size != size { layer.bounds.size = size }
        layer.contentsScale = scale.isFinite && scale > 0 ? scale : 1
    }

    func setPlayable(_ playable: Bool) { link?.isPaused = !playable }

    private var isSeen: Bool {
        guard let host = layer.hostView, let window = host.window, let parent = host.superview else { return true }
        return window.isVisible && !host.isHidden && parent.visibleRect.intersects(host.frame)
    }

    private func draw() {
        guard !isPainting, isSeen, let next = frame(size.width, size.height, layer.contentsScale, ProcessInfo.processInfo.systemUptime - start) else { return }
        if let shown, shown == next { return }
        isPainting = true
        Self.painting.async { [weak self, rain] in
            let image = rain.image(width: Int(next.width), height: Int(next.height), time: next.time)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isPainting = false
                guard let image else { return }
                self.layer.contents = image
                self.shown = next
            }
        }
    }
}

final class PortableLayerMount: LayerMount {
    let slot = LoomLayerSlot()
    private let layer: SimpleLayer

    var attached: Bool { slot.view.window != nil }
    var bounds: CGRect { slot.view.bounds }
    var frame: CGRect {
        get { slot.view.frame }
        set { slot.view.frame = newValue }
    }

    init(layer: LoomHostLayer, frame: CGRect) {
        self.layer = layer as? SimpleLayer ?? SimpleLayer()
        slot.view.frame = frame
        place(in: nil)
    }

    func place(in container: LoomHostLayer?) {
        let parent = container as? SimpleLayer ?? slot.view.layer
        guard layer.superlayer !== parent else { return }
        layer.removeFromSuperlayer()
        parent?.addSublayer(layer)
    }

    func tint(_ color: PlatformColor, amount: CGFloat) -> SIMD4<Float> {
        guard amount > 0.001, !color.components.isEmpty else { return .zero }
        let red, green, blue: CGFloat
        if color.components.count >= 3 {
            (red, green, blue) = (color.components[0], color.components[1], color.components[2])
        } else {
            (red, green, blue) = (color.components[0], color.components[0], color.components[0])
        }
        return SIMD4(Float(red), Float(green), Float(blue), Float(min(1, amount)))
    }

    func interaction(accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool, move: @escaping (CGPoint, Bool) -> Bool,
                     cancel: @escaping () -> Void, zoom: @escaping (Bool, Bool, CGFloat) -> Bool) {}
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

extension PortableHosts {
    func mountFilling(_ layer: LoomHostLayer, in slot: LoomHostLayer) -> SimpleLayer {
        let container = SimpleLayer()
        guard let layer = layer as? SimpleLayer, let slot = slot as? SimpleLayer else { return container }
        container.frame = slot.bounds
        slot.addSublayer(container)
        container.addSublayer(layer)
        let end = container.bounds, size = layer.bounds.size
        layer.position = CGPoint(x: end.minX + end.width * layer.anchorPoint.x, y: end.minY + end.height * layer.anchorPoint.y)
        if size.width > 0, size.height > 0 { layer.setAffineTransform(LoomTransform(a: end.width / size.width, b: 0, c: 0, d: end.height / size.height, tx: 0, ty: 0)) }
        return container
    }

    func frameOnScreen(_ layer: LoomHostLayer, in host: LoomHost) -> CGRect? {
        guard let window = host.hostView?.window, var top = layer as? SimpleLayer else { return nil }
        var frame = top.shownFrame
        while let parent = top.superlayer {
            let shown = parent.shownFrame, scale = parent.shownScale
            frame = CGRect(x: shown.minX + (frame.minX - parent.bounds.minX) * scale.width, y: shown.minY + (frame.minY - parent.bounds.minY) * scale.height,
                           width: frame.width * scale.width, height: frame.height * scale.height)
            top = parent
        }
        guard let view = top.hostView, view.window === window else { return nil }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    func picture(_ image: LoomImage) -> PlatformImage {
        guard image.size.width > 0, let pixels = image.cgImage(scale: SimpleLayer.screenScale) else { return .empty }
        let picture = PlatformImage(pixels)
        return PlatformImage(width: picture.width, height: picture.height, scale: CGFloat(picture.width) / image.size.width, storage: picture.storage)
    }

    func openMenuFrames(in window: PlatformWindow) -> [CGRect] {
        let hosts = window.contentHost?.subhosts ?? []
        return (hosts + hosts.flatMap(\.subhosts)).filter { $0.subhosts.first is LoomMenuPanel }.map { window.convertToScreen($0.rect($0.bounds, toHost: nil)) }
    }
}
