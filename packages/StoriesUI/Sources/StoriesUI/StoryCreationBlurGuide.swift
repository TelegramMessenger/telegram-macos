import AppKit

final class StoryCreationBlurGuide: NSView {
    private typealias Blur = StoryCreationColorSettings.Blur
    private enum Handle { case center, inner, outer, rotation }
    private struct Drag {
        let handle: Handle
        let start: CGPoint
        let blur: StoryCreationColorSettings.Blur
    }

    private(set) var blur = StoryCreationColorSettings.Blur()
    private var sourceSize = CGSize(width: 1, height: 1)
    private var sourceTransform = CGAffineTransform.identity
    private var drag: Drag?
    var onChange: ((StoryCreationColorSettings.Blur) -> Void)?
    override var isFlipped: Bool { true }

    func update(_ value: StoryCreationColorSettings.Blur, sourceSize: CGSize, transform: CGAffineTransform) {
        blur = value
        self.sourceSize = sourceSize
        sourceTransform = transform
        needsDisplay = true
    }

    private var transform: CGAffineTransform {
        sourceTransform.concatenating(CGAffineTransform(scaleX: bounds.width, y: bounds.height))
    }

    private var center: CGPoint { blur.center(in: CGRect(origin: .zero, size: sourceSize)) }

    override func draw(_ dirtyRect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let transform = transform
        let scale = max(0.001, hypot(transform.a, transform.b))
        let center = center
        let outer = blur.size * sourceSize.width
        context.saveGState()
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 19, cornerHeight: 19, transform: nil))
        context.clip()
        context.concatenate(transform)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.78).cgColor)
        context.setLineWidth(1.4 / scale)
        context.setLineDash(phase: 0, lengths: [5 / scale, 4 / scale])
        for radius in [outer * blur.falloff, outer] {
            if blur.mode == .radial {
                context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
            } else {
                let tangent = CGPoint(x: cos(blur.rotation), y: sin(blur.rotation))
                let span = hypot(sourceSize.width, sourceSize.height) * 3
                for side in [CGFloat(-1), 1] {
                    let x = center.x - tangent.y * radius * side
                    let y = center.y + tangent.x * radius * side
                    context.move(to: CGPoint(x: x - tangent.x * span, y: y - tangent.y * span))
                    context.addLine(to: CGPoint(x: x + tangent.x * span, y: y + tangent.y * span))
                }
                context.strokePath()
            }
        }
        context.setFillColor(NSColor.white.cgColor)
        let dot = 4 / scale
        context.fillEllipse(in: CGRect(x: center.x - dot, y: center.y - dot, width: 2 * dot, height: 2 * dot))
        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        let point = sourcePoint(event)
        let center = center
        let radius = blur.size * sourceSize.width
        let tolerance = 9 / max(0.001, hypot(transform.a, transform.b))
        let distance = focusDistance(from: center, to: point, blur: blur)
        let inner = radius * blur.falloff
        let ringTolerance = min(tolerance, (radius - inner) / 2)
        let handle: Handle
        if hypot(point.x - center.x, point.y - center.y) < tolerance * 0.65 {
            handle = .center
        } else if abs(distance - inner) < min(ringTolerance, inner * 0.65) {
            handle = .inner
        } else if abs(distance - radius) < ringTolerance {
            handle = .outer
        } else if blur.mode == .linear {
            handle = .rotation
        } else {
            return
        }
        drag = Drag(handle: handle, start: point, blur: blur)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = sourcePoint(event)
        var next = drag.blur
        let center = next.center(in: CGRect(origin: .zero, size: sourceSize))
        let delta = focusDistance(from: center, to: point, blur: next) - focusDistance(from: center, to: drag.start, blur: next)
        switch drag.handle {
        case .center:
            next.position.x = min(1, max(0, next.position.x + (point.x - drag.start.x) / sourceSize.width))
            next.position.y = min(1, max(0, next.position.y + (point.y - drag.start.y) / sourceSize.height))
        case .inner:
            next.falloff = min(0.94, max(0.05, next.falloff + delta / (next.size * sourceSize.width)))
        case .outer:
            next.size = min(1.5, max(0.05, next.size + delta / sourceSize.width))
        case .rotation:
            next.rotation += atan2(point.y - center.y, point.x - center.x) - atan2(drag.start.y - center.y, drag.start.x - center.x)
        }
        onChange?(next)
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
    }

    override func magnify(with event: NSEvent) {
        var next = blur
        next.size = min(1.5, max(0.05, next.size * (1 + event.magnification)))
        onChange?(next)
    }

    override func rotate(with event: NSEvent) {
        guard blur.mode == .linear else { return }
        var next = blur
        next.rotation -= CGFloat(event.rotation) * .pi / 180
        onChange?(next)
    }

    private func sourcePoint(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(transform.inverted())
    }

    private func focusDistance(from center: CGPoint, to point: CGPoint, blur: Blur) -> CGFloat {
        let x = point.x - center.x
        let y = point.y - center.y
        return blur.mode == .radial ? hypot(x, y) : abs(-x * sin(blur.rotation) + y * cos(blur.rotation))
    }
}
