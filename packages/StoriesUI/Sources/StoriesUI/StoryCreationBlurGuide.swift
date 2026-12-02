import AppKit

struct StoryCreationBlurGuide {
    typealias Blur = StoryCreationColorSettings.Blur

    enum Handle { case center, inner, outer, rotation }

    struct Drag {
        let handle: Handle
        let start: CGPoint
        let blur: Blur
    }

    struct Ring {
        let path: String
        let frame: CGRect
    }

    var blur = Blur()
    var sourceSize = CGSize(width: 1, height: 1)
    var sourceTransform = CGAffineTransform.identity

    init() {}

    init(blur: Blur, sourceSize: CGSize, sourceTransform: CGAffineTransform) {
        self.blur = blur
        self.sourceSize = sourceSize
        self.sourceTransform = sourceTransform
    }

    private enum Command {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)

        var points: [CGPoint] {
            switch self {
            case .move(let point), .line(let point): return [point]
            case .curve(let first, let second, let end): return [first, second, end]
            }
        }
    }

    func transform(in bounds: CGSize) -> CGAffineTransform {
        sourceTransform.concatenating(CGAffineTransform(scaleX: bounds.width, y: bounds.height))
    }

    private var center: CGPoint { blur.center(in: CGRect(origin: .zero, size: sourceSize)) }

    func dot(in bounds: CGSize) -> CGPoint {
        center.applying(transform(in: bounds))
    }

    func rings(in bounds: CGSize) -> [Ring] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        let transform = transform(in: bounds)
        let center = center
        let outer = blur.size * sourceSize.width
        var result: [Ring] = []
        for radius in [outer * blur.falloff, outer] {
            var commands: [Command] = []
            if blur.mode == .radial {
                commands = Self.ellipse(center: center, radius: radius, transform: transform)
            } else {
                let tangent = CGPoint(x: cos(blur.rotation), y: sin(blur.rotation))
                let span = hypot(sourceSize.width, sourceSize.height) * 3
                for side in [CGFloat(-1), 1] {
                    let x = center.x - tangent.y * radius * side
                    let y = center.y + tangent.x * radius * side
                    let from = CGPoint(x: x - tangent.x * span, y: y - tangent.y * span).applying(transform)
                    let to = CGPoint(x: x + tangent.x * span, y: y + tangent.y * span).applying(transform)
                    if let clipped = Self.clip(from, to, to: CGRect(origin: .zero, size: bounds)) {
                        commands.append(.move(clipped.0))
                        commands.append(.line(clipped.1))
                    }
                }
            }
            if let ring = Self.ring(commands) {
                result.append(ring)
            }
        }
        return result
    }

    func handle(at sourcePoint: CGPoint, in bounds: CGSize) -> Handle? {
        let transform = transform(in: bounds)
        let center = center
        let radius = blur.size * sourceSize.width
        let tolerance = 9 / max(0.001, hypot(transform.a, transform.b))
        let distance = focusDistance(from: center, to: sourcePoint, blur: blur)
        let inner = radius * blur.falloff
        let ringTolerance = min(tolerance, (radius - inner) / 2)
        if hypot(sourcePoint.x - center.x, sourcePoint.y - center.y) < tolerance * 0.65 {
            return .center
        } else if abs(distance - inner) < min(ringTolerance, inner * 0.65) {
            return .inner
        } else if abs(distance - radius) < ringTolerance {
            return .outer
        } else if blur.mode == .linear {
            return .rotation
        }
        return nil
    }

    func sourcePoint(_ point: CGPoint, in bounds: CGSize) -> CGPoint {
        point.applying(transform(in: bounds).inverted())
    }

    func dragged(_ drag: Drag, to point: CGPoint) -> Blur {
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
        return next
    }

    func magnified(by magnification: CGFloat) -> Blur {
        var next = blur
        next.size = min(1.5, max(0.05, next.size * (1 + magnification)))
        return next
    }

    func rotated(byDegrees degrees: CGFloat) -> Blur? {
        guard blur.mode == .linear else { return nil }
        var next = blur
        next.rotation -= degrees * .pi / 180
        return next
    }

    private func focusDistance(from center: CGPoint, to point: CGPoint, blur: Blur) -> CGFloat {
        let x = point.x - center.x
        let y = point.y - center.y
        return blur.mode == .radial ? hypot(x, y) : abs(-x * sin(blur.rotation) + y * cos(blur.rotation))
    }

    private static func ellipse(center: CGPoint, radius: CGFloat, transform: CGAffineTransform) -> [Command] {
        let k: CGFloat = 0.5522847498 * radius
        func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            CGPoint(x: center.x + dx, y: center.y + dy).applying(transform)
        }
        return [
            .move(point(radius, 0)),
            .curve(point(radius, k), point(k, radius), point(0, radius)),
            .curve(point(-k, radius), point(-radius, k), point(-radius, 0)),
            .curve(point(-radius, -k), point(-k, -radius), point(0, -radius)),
            .curve(point(k, -radius), point(radius, -k), point(radius, 0)),
        ]
    }

    private static func clip(_ from: CGPoint, _ to: CGPoint, to rect: CGRect) -> (CGPoint, CGPoint)? {
        var low: CGFloat = 0
        var high: CGFloat = 1
        let dx = to.x - from.x
        let dy = to.y - from.y
        let edges: [(CGFloat, CGFloat)] = [
            (-dx, from.x - rect.minX), (dx, rect.maxX - from.x),
            (-dy, from.y - rect.minY), (dy, rect.maxY - from.y),
        ]
        for (direction, distance) in edges {
            if direction == 0 {
                if distance < 0 { return nil }
            } else {
                let ratio = distance / direction
                if direction < 0 {
                    if ratio > high { return nil }
                    low = max(low, ratio)
                } else {
                    if ratio < low { return nil }
                    high = min(high, ratio)
                }
            }
        }
        return (CGPoint(x: from.x + dx * low, y: from.y + dy * low), CGPoint(x: from.x + dx * high, y: from.y + dy * high))
    }

    private static func ring(_ commands: [Command]) -> Ring? {
        let points = commands.flatMap { $0.points }
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let width = max(1, maxX - minX)
        let height = max(1, maxY - minY)
        func text(_ point: CGPoint) -> String {
            String(format: "%.2f %.2f", point.x - minX, point.y - minY)
        }
        var path = "M0 0 L0 0 "
        for command in commands {
            switch command {
            case .move(let point): path += "M\(text(point)) "
            case .line(let point): path += "L\(text(point)) "
            case .curve(let first, let second, let end): path += "C\(text(first)) \(text(second)) \(text(end)) "
            }
        }
        path += String(format: "M%.2f %.2f", width, height)
        return Ring(path: path, frame: CGRect(x: minX, y: minY, width: width, height: height))
    }
}
