import AppKit
import PlatformServices

final class RemoteWidgetView: NSView, PlatformRemoteWidgetView {
    static func make(width: CGFloat) -> PlatformRemoteWidgetView {
        Self(frame: CGRect(x: 0, y: 0, width: width, height: 300))
    }

    let hostedLayers = MacHostedLayers()
    private let content = MacStillLayer.make()
    private let surfaces = MacStillLayer.make()
    private var tracking: NSTrackingArea?
    private var occlusionObserver: NSObjectProtocol?
    private var scrollObservers: [NSObjectProtocol] = []
    private weak var watchedScroll: NSScrollView?
    private var occlusionTrusted = false
    private(set) var windowVisible = false

    var host: PlatformHost { self }
    var viewportThreshold: Double = 0 {
        didSet { watchScrolling() }
    }
    var onGeometryChanged: (() -> Void)?
    var onViewportChanged: (() -> Void)?
    var onVisibilityChanged: (() -> Void)?
    var onInput: ((PlatformRemoteWidgetInput) -> Void)?
    var onMenuClick: ((_ x: Double, _ y: Double, _ passThrough: @escaping () -> Void) -> Void)?
    var shouldScroll: ((CGPoint) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.contentsGravity = .resize
        layer?.addSublayer(content)
        surfaces.anchorPoint = .zero
        surfaces.masksToBounds = true
        surfaces.frame = bounds
        layer?.addSublayer(surfaces)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let occlusionObserver = occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        scrollObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override var isFlipped: Bool {
        return true
    }

    override var wantsUpdateLayer: Bool {
        return true
    }

    func show(surface: AnyObject, scale: CGFloat, frame: CGRect) {
        Platform.current.compositor.batch(animated: false) {
            content.contents = surface
            content.contentsScale = scale
            content.frame = frame
        }
    }

    func clearContent() {
        Platform.current.compositor.batch(animated: false) { content.contents = nil }
    }

    func attachHostedSurface(_ token: String) -> PlatformSurface? {
        hostedLayers.attach(token, to: surfaces)
    }

    func positionHostedSurface(_ surface: PlatformSurface, frame: CGRect, scale: CGFloat) {
        hostedLayers.position(surface, frame: frame, scale: scale)
    }

    func detachHostedSurface(_ surface: PlatformSurface) {
        hostedLayers.detach(surface)
    }

    var viewport: (top: Double, height: Double)? {
        guard Double(bounds.height) > viewportThreshold,
              let area = viewportArea, area.height > 0, area.intersects(bounds) else { return nil }
        return (Double(area.minY), Double(area.height))
    }

    private var viewportArea: CGRect? {
        guard window != nil else {
            return nil
        }
        if let clip = enclosingScrollView?.contentView {
            return convert(clip.bounds, from: clip)
        }
        let visible = visibleRect
        return visible.isEmpty ? nil : visible
    }

    private func watchScrolling() {
        let wanted = window != nil && Double(bounds.height) > viewportThreshold ? enclosingScrollView : nil
        guard wanted !== watchedScroll || (wanted != nil && scrollObservers.isEmpty) else {
            return
        }
        scrollObservers.forEach(NotificationCenter.default.removeObserver)
        scrollObservers.removeAll()
        watchedScroll = wanted
        guard let scroll = wanted else {
            return
        }
        let clip = scroll.contentView
        let changed: (Notification) -> Void = { [weak self] _ in
            self?.onViewportChanged?()
        }
        scrollObservers.append(NotificationCenter.default.addObserver(forName: Self.boundsDidChangeNotification, object: clip, queue: .main, using: changed))
        scrollObservers.append(NotificationCenter.default.addObserver(forName: Self.frameDidChangeNotification, object: clip, queue: .main, using: changed))
        if let document = scroll.documentView {
            scrollObservers.append(NotificationCenter.default.addObserver(forName: Self.frameDidChangeNotification, object: document, queue: .main, using: changed))
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        Platform.current.compositor.batch(animated: false) { surfaces.frame = bounds }
        watchScrolling()
        onGeometryChanged?()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        onViewportChanged?()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        watchScrolling()
        onViewportChanged?()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onGeometryChanged?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver = occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        occlusionObserver = nil
        occlusionTrusted = false
        if let window = window {
            occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                self?.occlusionTrusted = true
                self?.reportWindow()
            }
        }
        watchScrolling()
        reportWindow()
        onGeometryChanged?()
    }

    private func reportWindow() {
        let visible: Bool
        if let window = window {
            let occluded = !window.occlusionState.contains(.visible)
            if !occluded {
                occlusionTrusted = true
            }
            visible = occlusionTrusted ? !occluded : window.isVisible
        } else {
            visible = false
        }
        if visible != windowVisible {
            windowVisible = visible
            onVisibilityChanged?()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func forward(_ kind: PlatformRemoteWidgetInput.Kind, _ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicks: Int
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            clicks = event.clickCount
        default:
            clicks = 0
        }
        var input = PlatformRemoteWidgetInput(kind: kind, x: Double(point.x), y: Double(point.y), clickCount: clicks, modifiers: event.modifierFlags.rawValue)
        if kind == .scroll {
            input.deltaX = Double(event.scrollingDeltaX)
            input.deltaY = Double(event.scrollingDeltaY)
            input.precise = event.hasPreciseScrollingDeltas
            input.phase = event.phase.rawValue
            input.momentumPhase = event.momentumPhase.rawValue
        }
        onInput?(input)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        forward(.down, event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let onMenuClick else {
            super.rightMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        onMenuClick(Double(point.x), Double(point.y)) { [weak self] in
            guard let self = self, self.window != nil else {
                return
            }
            self.passMenuClick(event)
        }
    }

    private func passMenuClick(_ event: NSEvent) {
        super.rightMouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        forward(.drag, event)
    }

    override func mouseUp(with event: NSEvent) {
        forward(.up, event)
    }

    override func mouseMoved(with event: NSEvent) {
        forward(.move, event)
    }

    override func mouseExited(with event: NSEvent) {
        forward(.exit, event)
    }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if shouldScroll?(point) == true {
            forward(.scroll, event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

@_spi(WidgetRenderXPC)
public extension PlatformRemoteWidgetView {
    var macHostedLayers: MacHostedLayers? { (self as? RemoteWidgetView)?.hostedLayers }
}
