import Foundation
import TelegramRust

public struct CanvasTransform: Equatable, Sendable {
    public let width: Double
    public let height: Double
    public let radians: Double
    private let originalWidth: Double
    private let originalHeight: Double
    private let flipped: Bool
    private let cosine: Double
    private let sine: Double

    public init(width: Double, height: Double, angle: Double, flipped: Bool) {
        let radians = angle * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        self.radians = radians
        originalWidth = width
        originalHeight = height
        self.flipped = flipped
        self.cosine = cosine
        self.sine = sine
        self.width = abs(width * cosine) + abs(height * sine)
        self.height = abs(width * sine) + abs(height * cosine)
    }

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        let centeredX = (flipped ? originalWidth - x : x) - originalWidth / 2
        let centeredY = y - originalHeight / 2
        return (
            centeredX * cosine - centeredY * sine + width / 2,
            centeredX * sine + centeredY * cosine + height / 2
        )
    }
}

public enum CanvasVectorGeometry {
    public static func midPoint(
        start: (x: Double, y: Double),
        end: (x: Double, y: Double),
        mid: (x: Double, y: Double)
    ) -> (x: Double, y: Double) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let p1x = start.x + distance * mid.x * cos(angle)
        let p1y = start.y + distance * mid.x * sin(angle)
        let perpendicular = angle + .pi * 0.5
        return (
            p1x + distance * mid.y * cos(perpendicular),
            p1y + distance * mid.y * sin(perpendicular)
        )
    }

    public static func normalizedMid(
        start: (x: Double, y: Double),
        end: (x: Double, y: Double),
        midPoint: (x: Double, y: Double)
    ) -> (x: Double, y: Double) {
        let distance = max(0.001, hypot(end.x - start.x, end.y - start.y))
        let dx = end.x - start.x
        let dy = end.y - start.y
        let t = ((midPoint.x - start.x) * dx + (midPoint.y - start.y) * dy) / (distance * distance)
        let pointX = start.x + dx * t
        let pointY = start.y + dy * t
        var height = hypot(midPoint.x - pointX, midPoint.y - pointY) / distance
        let cross = dx * (midPoint.y - start.y) - dy * (midPoint.x - start.x)
        if cross < 0 {
            height = -height
        }
        return (t, height)
    }

    public static func densePoints(_ points: [(x: Double, y: Double)]) -> [(x: Double, y: Double)] {
        guard points.count > 2 else {
            return points
        }
        var result: [(x: Double, y: Double)] = [points[0]]
        var current = points[0]
        for i in 1 ..< points.count - 1 {
            let control = points[i]
            let end = (x: (control.x + points[i + 1].x) / 2.0, y: (control.y + points[i + 1].y) / 2.0)
            let length = hypot(control.x - current.x, control.y - current.y) + hypot(end.x - control.x, end.y - control.y)
            let steps = max(2, min(48, Int(length / 2.0)))
            for step in 1 ... steps {
                let t = Double(step) / Double(steps)
                let u = 1.0 - t
                let x = u * u * current.x + 2.0 * u * t * control.x + t * t * end.x
                let y = u * u * current.y + 2.0 * u * t * control.y + t * t * end.y
                result.append((x: x, y: y))
            }
            current = end
        }
        result.append(points[points.count - 1])
        return result
    }

    private static func flatPoints(_ points: [(x: Double, y: Double)], prefix: [Double] = []) -> [Double] {
        var flat = prefix
        flat.reserveCapacity(prefix.count + points.count * 2)
        for point in points {
            flat.append(point.x)
            flat.append(point.y)
        }
        return flat
    }

    public static func arrowHead(points: [(x: Double, y: Double)], lineWidth: Double, canvasWidth: Double, canvasHeight: Double) -> [(x: Double, y: Double)]? {
        guard points.count >= 3 else { return nil }
        let input = flatPoints(points, prefix: [lineWidth, canvasWidth, canvasHeight])
        var out = [Double](repeating: 0, count: 6)
        guard telegram_canvas_strokes_arrow_head(0, input, input.count * 8, &out, 48) == TELEGRAM_RUST_DONE else { return nil }
        return [(x: out[0], y: out[1]), (x: out[2], y: out[3]), (x: out[4], y: out[5])]
    }

    public static func markerBrushAlpha(alpha: Double, weight: Double) -> Double {
        let step = max(1.0, weight / 16.0)
        return min(1.0, alpha / max(1.0, weight / step) * 5.5)
    }

    public static func markerStamps(points: [(x: Double, y: Double)], weight: Double) -> [(x: Double, y: Double)] {
        guard !points.isEmpty else { return [] }
        let input = flatPoints(points)
        var out = [Double](repeating: 0, count: 1 + max(64, points.count * 12) * 2)
        guard telegram_canvas_strokes_marker_stamps(weight.bitPattern, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        let count = Int(out[0].bitPattern)
        if count * 2 + 1 > out.count {
            out = [Double](repeating: 0, count: 1 + count * 2)
            guard telegram_canvas_strokes_marker_stamps(weight.bitPattern, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        }
        return (0 ..< count).map { (x: out[1 + $0 * 2], y: out[2 + $0 * 2]) }
    }
}
