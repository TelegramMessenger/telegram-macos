import Foundation
import LoomCore
import LoomNavigation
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

private final class PageStage: LoomHostView {
    weak var strip: PortablePageStrip?

    override func scrollWheel(with event: LoomInputEvent) {
        if strip?.startsSwipe(event) != true { super.scrollWheel(with: event) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { strip?.completeTransition() }
    }

    func addHolder(at x: CGFloat) -> LoomHostView {
        let holder = LoomHostView(frame: bounds.offsetBy(dx: x, dy: 0))
        holder.autoresizingMask = [.width, .height]
        addSubview(holder)
        return holder
    }
}

final class PortablePageStrip: PageStrip {
    private struct Neighbour {
        let index: Int
        let identifier: String
        let page: HostedPage
        let holder: LoomHostView
    }

    private final class Turn {
        var neighbour: Neighbour?
        var otherHolder: LoomHostView?
        var swipe: LoomSwipeTracker?
        var scrolls: LoomEventMonitor?
    }

    private static let fingersPerPage: CGFloat = 1000
    private static let jumpDuration = 0.25
    private static let releaseDuration = 0.5
    private static let timing = LoomStageTiming(controlPoints: 0.25, 0.1, 0.25, 1)
    private let stage = PageStage(frame: .zero)
    private lazy var holder = stage.addHolder(at: 0)
    private weak var source: PageStripSource?
    private var cacheLimit = 0
    private var cachedPages: [String: HostedPage] = [:]
    private var cacheOrder: [String] = []
    private var currentIdentifier: String?
    private var index = 0
    private var turn: Turn?
    public private(set) var selectedPage: HostedPage?
    public var arrangedObjects: [Any] = [] {
        willSet { completeTransition() }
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
    public var selectedIndex: Int {
        get { index }
        set {
            completeTransition()
            select(newValue)
        }
    }

    func install(in host: LoomHost, source: PageStripSource, cacheLimit: Int) {
        self.source = source
        self.cacheLimit = max(0, cacheLimit)
        (stage.strip, stage.autoresizesSubviews, stage.autoresizingMask) = (self, true, [.width, .height])
        guard let host = host.hostView else { return }
        (stage.frame, host.autoresizesSubviews) = (host.bounds, true)
        host.addSubview(stage)
    }

    func invalidatePage(_ identifier: String) {
        cachedPages.removeValue(forKey: identifier)
        cacheOrder.removeAll { $0 == identifier }
    }

    func animateSelection(to index: Int) {
        let turn = begin()
        if stage.window != nil, index != selectedIndex { place(index, in: turn) }
        if let next = turn.neighbour { return show(next, in: turn, duration: Self.jumpDuration) }
        select(index)
        completeTransition()
    }

    func completeTransition() {
        guard let turn else { return }
        self.turn = nil
        turn.otherHolder?.removeFromSuperview()
        holder.stopSliding()
        holder.frame.origin.x = 0
        source?.pageTransitionEnded()
    }

    private func begin() -> Turn {
        completeTransition()
        let turn = Turn()
        self.turn = turn
        source?.pageTransitionBegan()
        return turn
    }

    fileprivate func startsSwipe(_ event: LoomInputEvent) -> Bool {
        guard event.eventPhase == .began, LoomSwipeTracker.begins(scrollingDeltaX: event.scrollingDeltaX, scrollingDeltaY: event.scrollingDeltaY) else { return false }
        let turn = begin()
        follow(LoomSwipeTracker(fingerDelta: Self.fingers(event), at: event.timestamp), in: turn, turned: true)
        turn.scrolls = LoomView.input.monitor([.scroll]) { [weak self] in self?.tracksSwipe($0) == true }
        return true
    }

    private static func fingers(_ event: LoomInputEvent) -> CGFloat {
        LoomSwipeTracker.fingerDelta(scrollingDeltaX: event.scrollingDeltaX, inverted: LoomView.isScrollInverted, rightToLeft: false)
    }

    private func tracksSwipe(_ event: LoomInputEvent) -> Bool {
        guard let turn, var swipe = turn.swipe, event.eventWindow === stage.window else { return false }
        switch event.eventPhase {
        case .changed:
            swipe.track(fingerDelta: Self.fingers(event), at: event.timestamp)
            let past = -swipe.distance
            if past > 0 {
                swipe = LoomSwipeTracker(fingerDelta: Self.fingers(event), at: event.timestamp)
                swipe.track(fingerDelta: 0, at: event.timestamp)
                swipe.settle(at: past)
            }
            follow(swipe, in: turn, turned: past > 0)
        case .began, .ended, .cancelled:
            release(swipe.ending(width: Self.fingersPerPage, at: event.timestamp, cancelled: event.eventPhase != .ended, flings: true), in: turn)
        default:
            break
        }
        return true
    }

    private func follow(_ swipe: LoomSwipeTracker, in turn: Turn, turned: Bool) {
        let back = swipe.direction == .back
        turn.swipe = swipe
        if turned { place(index + (back ? -1 : 1), in: turn) }
        let pages = swipe.distance / Self.fingersPerPage, free: CGFloat = turn.neighbour == nil ? 0 : 1
        let shown = (min(pages, free) + max(0, pages - free) / 4) * stage.bounds.width, offset = back ? shown : -shown
        holder.frame.origin.x = offset
        if let next = turn.neighbour { next.holder.frame.origin.x = side(of: next.index) + offset }
    }

    private func release(_ swipe: LoomSwipeTracker, in turn: Turn) {
        (turn.swipe, turn.scrolls) = (nil, nil)
        if swipe.phase == .committed, let next = turn.neighbour { return show(next, in: turn, duration: Self.releaseDuration) }
        slide(turn, otherTo: turn.neighbour.map { side(of: $0.index) } ?? 0, duration: Self.releaseDuration)
    }

    private func side(of other: Int) -> CGFloat { other < index ? -stage.bounds.width : stage.bounds.width }

    private func place(_ index: Int, in turn: Turn) {
        turn.otherHolder?.removeFromSuperview()
        (turn.neighbour, turn.otherHolder) = (nil, nil)
        guard let source, arrangedObjects.indices.contains(index) else { return }
        let object = arrangedObjects[index], identifier = source.pageIdentifier(for: object), page = readyPage(for: identifier, from: source)
        guard page !== selectedPage, let view = page.pageHost.hostView else { return }
        let next = Neighbour(index: index, identifier: identifier, page: page, holder: stage.addHolder(at: side(of: index)))
        view.frame = source.pageFrame(for: object)
        next.holder.addSubview(view)
        source.prepare(page, for: object)
        (turn.neighbour, turn.otherHolder) = (next, next.holder)
    }

    private func show(_ next: Neighbour, in turn: Turn, duration: TimeInterval) {
        let away = -side(of: next.index)
        (turn.otherHolder, holder) = (holder, next.holder)
        (index, currentIdentifier, selectedPage) = (next.index, next.identifier, next.page)
        source?.pageSelectionChanged(to: index)
        if turn === self.turn { slide(turn, otherTo: away, duration: duration) }
    }

    private func slide(_ turn: Turn, otherTo x: CGFloat, duration: TimeInterval) {
        if let other = turn.otherHolder { LoomNavigationStage.move(other, to: x, duration: duration, timing: Self.timing) }
        LoomNavigationStage.move(holder, to: 0, duration: duration, timing: Self.timing) { [weak self, weak turn] _ in
            if let turn, turn === self?.turn { self?.completeTransition() }
        }
    }

    private func select(_ next: Int) {
        let changed = next != index
        index = next
        guard arrangedObjects.indices.contains(index) else { return clearSelection() }
        showSelected(notify: changed)
    }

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
        let page = readyPage(for: identifier, from: source)
        if currentIdentifier != identifier || selectedPage !== page {
            removeCurrentView()
            if let view = page.pageHost.hostView {
                view.frame = source.pageFrame(for: object)
                holder.addSubview(view)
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

    private func readyPage(for identifier: String, from source: PageStripSource) -> HostedPage {
        if let page = cachedPages[identifier] {
            touch(identifier)
            return page
        }
        let page = source.makePage(for: identifier)
        store(page, for: identifier)
        return page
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
