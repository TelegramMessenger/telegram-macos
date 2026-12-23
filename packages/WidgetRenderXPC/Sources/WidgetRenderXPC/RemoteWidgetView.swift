import AppKit
import IOSurface
import QuartzCore

final class RemoteWidgetView: NSView {
    weak var owner: RemoteWidgetRenderer?
    let content = CALayer()
    let surfaces = CALayer()
    private var tracking: NSTrackingArea?
    private var occlusionObserver: NSObjectProtocol?
    private var scrollObservers: [NSObjectProtocol] = []
    private weak var watchedScroll: NSScrollView?
    private var occlusionTrusted = false
    private(set) var windowVisible = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.contentsGravity = .resize
        content.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        layer?.addSublayer(content)
        surfaces.anchorPoint = .zero
        surfaces.masksToBounds = true
        surfaces.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "sublayers": NSNull()]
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

    func show(_ surface: IOSurface, size: CGSize, top: CGFloat, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.contents = surface
        content.contentsScale = scale
        content.frame = CGRect(origin: CGPoint(x: 0, y: top), size: size)
        CATransaction.commit()
    }

    var viewportArea: CGRect? {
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
        let wanted = window != nil && Double(bounds.height) > WidgetRenderXPCInterface.windowThreshold ? enclosingScrollView : nil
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
            self?.owner?.viewportChanged()
        }
        scrollObservers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: changed))
        scrollObservers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main, using: changed))
        if let document = scroll.documentView {
            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main, using: changed))
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaces.frame = bounds
        CATransaction.commit()
        watchScrolling()
        owner?.geometryChanged()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        owner?.viewportChanged()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        watchScrolling()
        owner?.viewportChanged()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        owner?.geometryChanged()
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
        owner?.geometryChanged()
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
            owner?.visibilityChanged()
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

    private func forward(_ kind: WidgetRemoteInput.Kind, _ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicks: Int
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            clicks = event.clickCount
        default:
            clicks = 0
        }
        var input = WidgetRemoteInput(kind: kind, x: Double(point.x), y: Double(point.y), clickCount: clicks, modifiers: event.modifierFlags.rawValue)
        if kind == .scroll {
            input.deltaX = Double(event.scrollingDeltaX)
            input.deltaY = Double(event.scrollingDeltaY)
            input.precise = event.hasPreciseScrollingDeltas
            input.phase = event.phase.rawValue
            input.momentumPhase = event.momentumPhase.rawValue
        }
        owner?.input(input)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        forward(.down, event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let owner = owner else {
            super.rightMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        owner.ask(WidgetRemoteAsk(call: .menuClick, x: Double(point.x), y: Double(point.y)), timeout: RemoteWidgetView.menuClaimTimeout) { [weak self, weak owner] answer in
            guard !answer.ok else {
                return
            }
            owner?.revokeMenuGrant()
            guard let self = self, self.window != nil else {
                return
            }
            self.passMenuClick(event)
        }
    }

    static let menuClaimTimeout: TimeInterval = 0.15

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
        if owner?.scrolls(at: point) == true {
            forward(.scroll, event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

enum WidgetSurfaceColor {
    static let sRGB: CFPropertyList? = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()

    static func adopt(_ surface: IOSurface) {
        surface.removeAllAttachments()
        if let sRGB { surface.setAttachment(sRGB, forKey: kIOSurfaceColorSpace as String) }
    }
}
