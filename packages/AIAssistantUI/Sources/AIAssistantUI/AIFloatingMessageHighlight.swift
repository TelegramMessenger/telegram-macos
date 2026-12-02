import Cocoa
import TGUIKit
import TelegramTheme
import TelegramUtils
import Postbox
import LocalAgent
import AvatarUI

public struct AIFloatingMessageTarget {
    public let message: Message
    public let chat: Peer?
    public let rect: NSRect
    public let view: NSView
    public let overlay: NSView?
    public let cornerRadius: CGFloat
    public let behind: NSView?
    public let makeShape: (() -> CALayer?)?
    public let shape: CGPath?
    public let quote: AIAssistantRecord.Quote

    public init(message: Message, chat: Peer? = nil, rect: NSRect, view: NSView, overlay: NSView? = nil, cornerRadius: CGFloat, behind: NSView?, makeShape: (() -> CALayer?)?, shape: CGPath? = nil, quote: AIAssistantRecord.Quote) {
        self.message = message
        self.chat = chat
        self.rect = rect
        self.view = view
        self.overlay = overlay
        self.cornerRadius = cornerRadius
        self.behind = behind
        self.makeShape = makeShape
        self.shape = shape
        self.quote = quote
    }

    public static func quote(_ message: Message, chat: Peer) -> AIAssistantRecord.Quote {
        var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.media.isEmpty {
            text = text.isEmpty ? "[media]" : "\(text) [with media]"
        }
        let author = message.author?.displayTitle ?? chat.displayTitle
        return AIAssistantRecord.Quote(peer: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id, chat: chat.displayTitle, author: author, text: text)
    }
}

public struct AIFloatingPeerTarget {
    public let peer: Peer
    public let rect: NSRect
    public let view: NSView
    public let cornerRadius: CGFloat

    public init(peer: Peer, rect: NSRect, view: NSView, cornerRadius: CGFloat) {
        self.peer = peer
        self.rect = rect
        self.view = view
        self.cornerRadius = cornerRadius
    }
}

final class AIFloatingMessageHighlight {
    private static let glowInset: CGFloat = 18
    static let palette: [NSColor] = [
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
        NSColor(red: 0.45, green: 0.72, blue: 1.00, alpha: 1),
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
        NSColor(red: 0.45, green: 0.72, blue: 1.00, alpha: 1),
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
    ]

    private weak var view: NSView?
    private weak var behind: NSView?
    private weak var overlay: NSView?
    private let bottom: Bool
    private let zoomRect: NSRect
    private let container = CALayer()
    private let glow: CAGradientLayer
    private let glowHolder = CALayer()
    private let line: CAGradientLayer
    private let lineHolder = CALayer()
    private var lineWidth: CGFloat = 1
    private static let raisedZ: CGFloat = 1000
    private var lowered: [(layer: CALayer, z: CGFloat)] = []
    private static var owners: [ObjectIdentifier: ObjectIdentifier] = [:]
    private static var originals: [ObjectIdentifier: CGFloat] = [:]

    convenience init(target: AIFloatingMessageTarget) {
        self.init(rect: target.rect, view: target.view, cornerRadius: target.cornerRadius, behind: target.behind, makeShape: target.makeShape, shape: target.shape, overlay: target.overlay)
    }

    convenience init(target: AIFloatingPeerTarget) {
        self.init(rect: target.rect, view: target.view, cornerRadius: target.cornerRadius, behind: nil, makeShape: nil, overlay: target.view.window?.contentView)
    }

    convenience init(target: AIFloatingWindowTarget) {
        self.init(rect: target.rect, view: target.view, cornerRadius: target.cornerRadius, behind: nil, makeShape: nil, overlay: target.view.window?.contentView)
    }

    init(rect: NSRect, view: NSView, cornerRadius: CGFloat, behind: NSView?, makeShape: (() -> CALayer?)?, shape: CGPath? = nil, overlay: NSView? = nil, bottom: Bool = false) {
        self.bottom = bottom
        self.view = view
        self.behind = behind
        self.overlay = overlay
        self.zoomRect = view.convert(rect, from: nil)
        let host = overlay ?? behind?.superview ?? view
        let local = host.convert(rect, from: nil)
        let inset = AIFloatingMessageHighlight.glowInset
        container.frame = local.insetBy(dx: -inset, dy: -inset)
        container.masksToBounds = false
        container.opacity = 0

        let shapeRect = CGRect(x: inset, y: inset, width: local.width, height: local.height)
        let side = hypot(container.bounds.width, container.bounds.height)
        let square = CGRect(x: container.bounds.midX - side / 2, y: container.bounds.midY - side / 2, width: side, height: side)

        func gradient() -> CAGradientLayer {
            let layer = CAGradientLayer()
            if #available(macOS 10.14, *) {
                layer.type = .conic
            }
            layer.colors = AIFloatingMessageHighlight.palette.map(\.cgColor)
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 0.5, y: 0)
            layer.frame = square
            return layer
        }
        glow = gradient()
        line = gradient()
        glowHolder.frame = container.bounds
        glowHolder.opacity = 0.35
        glowHolder.addSublayer(glow)
        lineHolder.frame = container.bounds
        lineHolder.addSublayer(line)

        if let makeShape, let glowShape = makeShape(), let lineShape = makeShape() {
            glowShape.frame = shapeRect
            glowShape.shadowColor = NSColor.black.cgColor
            glowShape.shadowOpacity = 1
            glowShape.shadowRadius = 5
            glowShape.shadowOffset = .zero
            let glowMask = CALayer()
            glowMask.frame = container.bounds
            glowMask.addSublayer(glowShape)
            glowHolder.mask = glowMask
            lineShape.frame = shapeRect.insetBy(dx: -lineWidth, dy: -lineWidth)
            let lineMask = CALayer()
            lineMask.frame = container.bounds
            lineMask.addSublayer(lineShape)
            lineHolder.mask = lineMask
            container.addSublayer(glowHolder)
            container.addSublayer(lineHolder)
        } else {
            let radius = min(cornerRadius, min(local.width, local.height) / 2)
            var placement = host.isFlipped
                ? CGAffineTransform(translationX: inset, y: inset)
                : CGAffineTransform(translationX: inset, y: inset + local.height).scaledBy(x: 1, y: -1)
            let path = shape?.copy(using: &placement) ?? CGPath(roundedRect: shapeRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            let fill = CAShapeLayer()
            fill.frame = container.bounds
            fill.path = path
            fill.fillColor = theme.colors.accent.withAlphaComponent(theme.colors.isDark ? 0.10 : 0.06).cgColor
            container.addSublayer(fill)
            let glowMask = CAShapeLayer()
            glowMask.frame = container.bounds
            glowMask.path = path
            glowMask.fillColor = nil
            glowMask.strokeColor = NSColor.black.cgColor
            glowMask.lineWidth = 1.5
            glowMask.shadowColor = NSColor.black.cgColor
            glowMask.shadowOpacity = 1
            glowMask.shadowRadius = 5
            glowMask.shadowOffset = .zero
            glowHolder.mask = glowMask
            glowHolder.opacity = 0.3
            let lineMask = CAShapeLayer()
            lineMask.frame = container.bounds
            lineMask.path = path
            lineMask.fillColor = nil
            lineMask.strokeColor = NSColor.black.cgColor
            lineMask.lineWidth = 1
            lineHolder.mask = lineMask
            container.addSublayer(glowHolder)
            container.addSublayer(lineHolder)
        }
    }

    private func rotate(period: CFTimeInterval) {
        for layer in [glow, line] {
            let current = (layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue ?? 0
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = current
            spin.toValue = current - 2 * .pi
            spin.duration = period
            spin.repeatCount = .infinity
            layer.add(spin, forKey: "spin")
        }
    }

    private func zoom(_ scale: CGFloat) -> CATransform3D {
        guard let layer = view?.layer else {
            return CATransform3DIdentity
        }
        let size = layer.bounds.size
        let anchor = CGPoint(x: layer.anchorPoint.x * size.width, y: layer.anchorPoint.y * size.height)
        let center = CGPoint(x: zoomRect.midX - anchor.x, y: zoomRect.midY - anchor.y)
        var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -center.x, -center.y, 0)
    }

    @discardableResult
    private func animateZoom(to scale: CGFloat) -> CFTimeInterval {
        guard overlay == nil, let layer = view?.layer else {
            return 0
        }
        let target = zoom(scale)
        let animation = CASpringAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? layer.transform)
        animation.toValue = NSValue(caTransform3D: target)
        animation.damping = 16
        animation.stiffness = 240
        animation.mass = 1
        animation.duration = animation.settlingDuration
        layer.transform = target
        layer.add(animation, forKey: "aiFocus")
        return animation.duration
    }

    private func fade(_ layer: CALayer, to value: Float, duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = layer.presentation()?.opacity ?? layer.opacity
        animation.toValue = value
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.opacity = value
        layer.add(animation, forKey: "fade")
    }

    private func raise() {
        let inside = behind.flatMap { behind in view.map { behind.isDescendant(of: $0) } } ?? true
        let layers = (inside ? [view?.layer] : [view?.layer, behind?.layer]).compactMap { $0 }
        lowered = layers.map { layer in
            let key = ObjectIdentifier(layer)
            let original = AIFloatingMessageHighlight.originals[key] ?? layer.zPosition
            AIFloatingMessageHighlight.originals[key] = original
            AIFloatingMessageHighlight.owners[key] = ObjectIdentifier(self)
            return (layer, original)
        }
        layers.forEach { $0.zPosition = AIFloatingMessageHighlight.raisedZ }
        if !inside {
            container.zPosition = AIFloatingMessageHighlight.raisedZ - 1
        }
    }

    private func lower() {
        for item in lowered {
            let key = ObjectIdentifier(item.layer)
            guard AIFloatingMessageHighlight.owners[key] == ObjectIdentifier(self) else {
                continue
            }
            AIFloatingMessageHighlight.owners.removeValue(forKey: key)
            AIFloatingMessageHighlight.originals.removeValue(forKey: key)
            item.layer.zPosition = item.z
        }
        lowered = []
    }

    private func scale(from: CGFloat, to: CGFloat, duration: CFTimeInterval) {
        let current = (container.presentation()?.value(forKeyPath: "transform.scale") as? NSNumber).map { CGFloat($0.doubleValue) } ?? from
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = current
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.transform = CATransform3DMakeScale(to, to, 1)
        CATransaction.commit()
        container.add(animation, forKey: "scale")
    }

    func show() {
        if let host = overlay?.layer, bottom {
            host.insertSublayer(container, at: 0)
        } else if let host = overlay?.layer {
            container.zPosition = AIFloatingMessageHighlight.raisedZ
            host.addSublayer(container)
        } else {
            raise()
            if let behind, let host = behind.superview?.layer, let below = behind.layer, below.superlayer === host {
                host.insertSublayer(container, below: below)
            } else if let layer = view?.layer {
                layer.insertSublayer(container, at: 0)
            } else {
                return
            }
        }
        fade(container, to: 1, duration: 0.3)
        scale(from: 0.97, to: 1, duration: 0.3)
        rotate(period: 3.2)
        animateZoom(to: 1.03)
    }

    func arm() {
        rotate(period: 1.4)
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [0.35, 0.7, 0.55]
        pulse.keyTimes = [0, 0.35, 1]
        pulse.duration = 0.5
        glowHolder.opacity = 0.55
        glowHolder.add(pulse, forKey: "pulse")
        animateZoom(to: 1.055)
    }

    func hide() {
        let container = self.container
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            container.removeFromSuperlayer()
        }
        fade(container, to: 0, duration: 0.22)
        scale(from: 1, to: 0.98, duration: 0.22)
        CATransaction.commit()
        let duration = animateZoom(to: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + min(duration, 0.6)) { [self] in
            self.lower()
        }
    }
}
