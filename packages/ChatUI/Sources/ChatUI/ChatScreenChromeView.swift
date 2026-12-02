import Cocoa
import LoomCore
import LoomUI

final class ChatScreenChromeView: NSView {
    weak var loomView: LoomView?
    private var installed: [NSTrackingArea] = []

    var trackedRects: [NSRect] = [] {
        didSet {
            if oldValue != trackedRects {
                restrictTracking()
            }
        }
    }

    override var isFlipped: Bool {
        true
    }

    override var nextResponder: NSResponder? {
        get {
            (superview?.superview as? ChatScreenLoomRootView)?.superview ?? super.nextResponder
        }
        set {
            super.nextResponder = newValue
        }
    }

    var pressPanels: [NSRect] = []
    private var pressedPanel: NSRect?
    private var panelPressed = false
    static let pressKey = "chatScreen.press"
    static let pressScale: CGFloat = 1.03

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let loomView, !isHidden, let superview else { return nil }
        let local = loomView.convert(point, from: superview)
        guard loomView.bounds.contains(local), loomView.interactiveElement(at: local) != nil else { return nil }
        if pressPanels.contains(where: { $0.contains(local) }) {
            return self
        }
        return loomView
    }

    override func mouseDown(with event: NSEvent) {
        if let loomView {
            let point = loomView.convert(event.locationInWindow, from: nil)
            if let panel = pressPanels.first(where: { $0.contains(point) }) {
                pressedPanel = panel
                pressMedia(true)
            }
        }
        loomView?.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let panel = pressedPanel, let loomView {
            pressMedia(panel.contains(loomView.convert(event.locationInWindow, from: nil)))
        }
        loomView?.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if pressedPanel != nil {
            pressMedia(false)
            pressedPanel = nil
        }
        loomView?.mouseUp(with: event)
    }

    private var forwardingRightMouse = false

    override func rightMouseDown(with event: NSEvent) {
        guard !forwardingRightMouse, let loomView else {
            super.rightMouseDown(with: event)
            return
        }
        forwardingRightMouse = true
        loomView.rightMouseDown(with: event)
        forwardingRightMouse = false
    }

    static func pressTransform(center: CGPoint, anchor: CGPoint, scale: CGFloat) -> CATransform3D {
        let dx = center.x - anchor.x
        let dy = center.y - anchor.y
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1), -dx, -dy, 0)
    }

    private func pressMedia(_ on: Bool) {
        guard let loomView, let panel = pressedPanel, on != panelPressed else { return }
        panelPressed = on
        let center = loomView.convertToLayer(NSPoint(x: panel.midX, y: panel.midY))
        for subview in loomView.subviews where panel.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = ChatScreenChromeView.pressTransform(center: center, anchor: layer.position, scale: ChatScreenChromeView.pressScale)
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 5
            spring.stiffness = 900
            spring.damping = 88
            spring.duration = spring.settlingDuration
            spring.timingFunction = CAMediaTimingFunction(name: .linear)
            spring.speed = Float(spring.duration / 0.3)
            spring.fromValue = NSValue(caTransform3D: on ? CATransform3DIdentity : target)
            spring.toValue = NSValue(caTransform3D: on ? target : CATransform3DIdentity)
            spring.isRemovedOnCompletion = !on
            spring.fillMode = .forwards
            layer.add(spring, forKey: ChatScreenChromeView.pressKey)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            self?.restrictTracking()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        restrictTracking()
    }

    func restrictTracking() {
        guard let loomView else { return }
        for area in loomView.trackingAreas where area.options.contains(.inVisibleRect) && (area.owner as AnyObject?) === loomView {
            loomView.removeTrackingArea(area)
        }
        for area in installed {
            loomView.removeTrackingArea(area)
        }
        installed = trackedRects.map { NSTrackingArea(rect: $0, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: loomView, userInfo: nil) }
        for area in installed {
            loomView.addTrackingArea(area)
        }
    }

    override func isAccessibilityElement() -> Bool {
        false
    }
}
