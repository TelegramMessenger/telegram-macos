import CoreGraphics
import Foundation

public struct DictationRGB: Equatable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat

    public init(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ tone: (CGFloat, CGFloat, CGFloat)) {
        self.init(tone.0, tone.1, tone.2)
    }
}

public struct DictationLightningPalette: Equatable, Sendable {
    public let core: DictationRGB
    public let hot: DictationRGB
    public let glow: DictationRGB

    public static let ice = DictationLightningPalette(core: DictationRGB(DictationFlightTint.stops[3]), hot: DictationRGB(DictationFlightTint.stops[2]), glow: DictationRGB(DictationFlightTint.stops[0]))
    public static let ember = DictationLightningPalette(core: DictationRGB(1, 0.97, 0.92), hot: DictationRGB(1, 0.6, 0.36), glow: DictationRGB(0.96, 0.13, 0.06))
    public static let current = ice
}

public struct DictationBolt: Equatable, Sendable {
    public let points: [CGPoint]
    public let weight: CGFloat

    public init(points: [CGPoint], weight: CGFloat) {
        self.points = points
        self.weight = weight
    }
}

public enum DictationLightning {
    public static let step = 1.0 / 60.0
    public static let steps = 14
    public static let depth = 2
    public static let acrossShare: CGFloat = 0.22
    public static let arcShare: CGFloat = 0.46
    public static let blink: [Float] = [1, 0.3, 0.65, 0.15, 0]

    public static var life: Double {
        step * Double(steps)
    }

    public static func random(_ seed: Int, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        DictationFlightPath.random(seed, a, b)
    }

    public static func brightness(step k: Int) -> CGFloat {
        guard k >= 0, k < steps else { return 0 }
        let pulse: CGFloat = k % 3 == 1 ? 0.45 : 1
        let tail: CGFloat = k < steps - 4 ? 1 : k < steps - 2 ? 0.7 : 0.4
        return pulse * tail
    }

    public static func count(step k: Int, of total: Int) -> Int {
        max(2, Int((CGFloat(total) * (1 - 0.55 * CGFloat(min(max(k, 0), steps)) / CGFloat(steps))).rounded()))
    }

    public static func jag(from a: CGPoint, to b: CGPoint, roughness: CGFloat, depth: Int, seed: Int) -> [CGPoint] {
        var points = [a, b]
        var offset = hypot(b.x - a.x, b.y - a.y) * roughness
        for level in 0..<max(depth, 0) {
            var next: [CGPoint] = [points[0]]
            for index in 0..<(points.count - 1) {
                let p = points[index]
                let q = points[index + 1]
                let dx = q.x - p.x
                let dy = q.y - p.y
                let span = max(hypot(dx, dy), 1e-3)
                let shift = random(seed &* 31 &+ level &* 977 &+ index &* 7, -1, 1) * offset
                next.append(CGPoint(x: (p.x + q.x) / 2 - dy / span * shift, y: (p.y + q.y) / 2 + dx / span * shift))
                next.append(q)
            }
            points = next
            offset *= 0.55
        }
        return points
    }

    public static func perimeter(_ u: CGFloat, centre: CGPoint, width: CGFloat, height: CGFloat) -> (point: CGPoint, normal: CGVector) {
        let a = width / 2 + 1.5
        let b = height / 2 + 1
        var s = (u - floor(u)) * 4 * (a + b)
        if s < 2 * a {
            return (CGPoint(x: centre.x - a + s, y: centre.y + b), CGVector(dx: 0, dy: 1))
        }
        s -= 2 * a
        if s < 2 * b {
            return (CGPoint(x: centre.x + a, y: centre.y + b - s), CGVector(dx: 1, dy: 0))
        }
        s -= 2 * b
        if s < 2 * a {
            return (CGPoint(x: centre.x + a - s, y: centre.y - b), CGVector(dx: 0, dy: -1))
        }
        s -= 2 * a
        return (CGPoint(x: centre.x - a, y: centre.y - b + s), CGVector(dx: -1, dy: 0))
    }

    public static func sparks(centre: CGPoint, width: CGFloat, height: CGFloat, count: Int, seed: Int, step: Int) -> [DictationBolt] {
        let shape = seed &* 7919 &+ step &* 104_729
        let scale = min(max(height / 18, 0.7), 1.6)
        return (0..<max(count, 0)).map { index in
            let n = shape &* 31 &+ index &* 97
            let u = random(n, 0, 1)
            let (p, normal) = perimeter(u, centre: centre, width: width, height: height)
            let kind = random(n + 1, 0, 1)
            if kind < acrossShare {
                let a = CGPoint(x: centre.x + random(n + 2, -0.46, 0.3) * width, y: centre.y + random(n + 3, -0.4, 0.4) * height)
                let tilt = random(n + 6, -0.5, 0.5)
                let span = min(random(n + 7, 8, 18) * scale, width * 0.9)
                let b = CGPoint(x: min(a.x + cos(tilt) * span, centre.x + width / 2), y: a.y + sin(tilt) * span * 0.6)
                return DictationBolt(points: jag(from: a, to: b, roughness: 0.5, depth: depth, seed: n + 4), weight: random(n + 5, 0.5, 0.75))
            }
            if kind < arcShare {
                let (q, other) = perimeter(u + random(n + 2, 0.03, 0.09), centre: centre, width: width, height: height)
                let lift = random(n + 3, 2, 5) * scale
                let bow = CGVector(dx: normal.dx + other.dx, dy: normal.dy + other.dy)
                let length = max(hypot(bow.dx, bow.dy), 1e-3)
                let raw = jag(from: p, to: q, roughness: 0.5, depth: depth, seed: n + 4)
                let last = CGFloat(raw.count - 1)
                let points = raw.enumerated().map { offset, point in
                    let k = sin(.pi * CGFloat(offset) / last) * lift
                    return CGPoint(x: point.x + bow.dx / length * k, y: point.y + bow.dy / length * k)
                }
                return DictationBolt(points: points, weight: random(n + 5, 0.55, 0.8))
            }
            let turn = random(n + 2, -0.7, 0.7)
            let direction = CGVector(dx: normal.dx * cos(turn) - normal.dy * sin(turn), dy: normal.dx * sin(turn) + normal.dy * cos(turn))
            let reach = random(n + 3, 4, 13) * scale
            let start = CGPoint(x: p.x - direction.dx, y: p.y - direction.dy)
            let end = CGPoint(x: p.x + direction.dx * reach, y: p.y + direction.dy * reach)
            return DictationBolt(points: jag(from: start, to: end, roughness: 0.48, depth: depth, seed: n + 4), weight: random(n + 5, 0.6, 1))
        }
    }

    public static func dissolve(centre: CGPoint, width: CGFloat, height: CGFloat, count: Int, seed: Int) -> [DictationDust] {
        (0..<max(count, 0)).map { index in
            let n = seed &* 131 &+ index &* 7
            let x = random(n, -0.48, 0.48) * width
            let y = random(n + 1, -0.32, 0.32) * height
            let away = atan2(y * 1.6, x) + random(n + 2, -0.5, 0.5)
            let speed = 60 + pow(random(n + 3, 0, 1), 1.5) * 260
            return DictationDust(start: CGPoint(x: centre.x + x, y: centre.y + y), velocity: CGVector(dx: cos(away) * speed, dy: sin(away) * speed * 0.7 + 30), life: Double(random(n + 4, 0.22, 0.36)), size: random(n + 5, 0.35, 0.75), color: index % 3)
        }
    }

    public static func ribbon(_ points: [CGPoint], width: CGFloat, taper: CGFloat = 0.75) -> [CGPoint] {
        guard points.count > 1 else { return [] }
        let last = CGFloat(points.count - 1)
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for (index, point) in points.enumerated() {
            let previous = points[max(index - 1, 0)]
            let next = points[min(index + 1, points.count - 1)]
            let dx = next.x - previous.x
            let dy = next.y - previous.y
            let span = max(hypot(dx, dy), 1e-3)
            let half = width * (1 - taper * CGFloat(index) / last) / 2
            left.append(CGPoint(x: point.x - dy / span * half, y: point.y + dx / span * half))
            right.append(CGPoint(x: point.x + dy / span * half, y: point.y - dx / span * half))
        }
        return left + right.reversed()
    }

    public static func bounds(_ frames: [[DictationBolt]], margin: CGFloat) -> CGRect {
        var rect = CGRect.null
        for bolt in frames.joined() {
            for point in bolt.points {
                rect = rect.union(CGRect(origin: point, size: .zero))
            }
        }
        return rect.isNull ? .zero : rect.insetBy(dx: -margin, dy: -margin)
    }
}
