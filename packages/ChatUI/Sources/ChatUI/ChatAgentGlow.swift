import Cocoa
import TGUIKit
import TelegramTheme
import TelegramUtils

public final class ChatAgentGlow {
    static let palette: [NSColor] = [
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
        NSColor(red: 0.45, green: 0.72, blue: 1.00, alpha: 1),
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
        NSColor(red: 0.45, green: 0.72, blue: 1.00, alpha: 1),
        NSColor(red: 0.20, green: 0.52, blue: 1.00, alpha: 1),
    ]
    private static let inset: CGFloat = 16
    private static let period: CFTimeInterval = 2.4

    private let container = CALayer()
    private let glowHolder = CALayer()
    private let lineHolder = CALayer()
    private let glow: CAGradientLayer
    private let line: CAGradientLayer
    private var finished = false

    public init(host: CALayer, rect: NSRect, cornerRadius: CGFloat) {
        let inset = ChatAgentGlow.inset
        container.frame = rect.insetBy(dx: -inset, dy: -inset)
        container.masksToBounds = false
        container.zPosition = 1000
        container.opacity = 0
        let shapeRect = CGRect(x: inset, y: inset, width: rect.width, height: rect.height)
        let side = hypot(container.bounds.width, container.bounds.height)
        let square = CGRect(x: container.bounds.midX - side / 2, y: container.bounds.midY - side / 2, width: side, height: side)
        func gradient() -> CAGradientLayer {
            let layer = CAGradientLayer()
            if #available(macOS 10.14, *) {
                layer.type = .conic
            }
            layer.colors = ChatAgentGlow.palette.map(\.cgColor)
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 0.5, y: 0)
            layer.frame = square
            return layer
        }
        glow = gradient()
        line = gradient()
        let radius = min(cornerRadius, min(rect.width, rect.height) / 2)
        let path = CGPath(roundedRect: shapeRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let fill = CAShapeLayer()
        fill.frame = container.bounds
        fill.path = path
        fill.fillColor = theme.colors.accent.withAlphaComponent(theme.colors.isDark ? 0.10 : 0.06).cgColor
        container.addSublayer(fill)
        glowHolder.frame = container.bounds
        glowHolder.addSublayer(glow)
        let glowMask = CAShapeLayer()
        glowMask.frame = container.bounds
        glowMask.path = path
        glowMask.fillColor = nil
        glowMask.strokeColor = NSColor.black.cgColor
        glowMask.lineWidth = 1.5
        glowMask.shadowColor = NSColor.black.cgColor
        glowMask.shadowOpacity = 1
        glowMask.shadowRadius = 6
        glowMask.shadowOffset = .zero
        glowHolder.mask = glowMask
        glowHolder.opacity = 0.45
        lineHolder.frame = container.bounds
        lineHolder.addSublayer(line)
        let lineMask = CAShapeLayer()
        lineMask.frame = container.bounds
        lineMask.path = path
        lineMask.fillColor = nil
        lineMask.strokeColor = NSColor.black.cgColor
        lineMask.lineWidth = 1.2
        lineHolder.mask = lineMask
        container.addSublayer(glowHolder)
        container.addSublayer(lineHolder)
        host.addSublayer(container)
    }

    static var isReduced: Bool {
        return TelegramUtilsHooks.shared.isLite(.animations) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public func show() {
        container.opacity = 1
        container.animateAlpha(from: 0, to: 1, duration: 0.25)
        guard !ChatAgentGlow.isReduced else {
            return
        }
        for layer in [glow, line] {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = ChatAgentGlow.period
            spin.repeatCount = .infinity
            layer.add(spin, forKey: "spin")
        }
    }

    public func finish() {
        guard !finished else {
            return
        }
        finished = true
        let container = self.container
        container.opacity = 0
        container.animateAlpha(from: 1, to: 0, duration: 0.3, removeOnCompletion: true, completion: { _ in
            container.removeFromSuperlayer()
        })
    }
}
