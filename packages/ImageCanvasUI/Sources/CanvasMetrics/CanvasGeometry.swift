import Foundation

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

    public static func arrowHead(
        points: [(x: Double, y: Double)],
        lineWidth: Double,
        canvasWidth: Double,
        canvasHeight: Double
    ) -> [(x: Double, y: Double)]? {
        let dense = densePoints(points)
        guard dense.count > 4, let last = dense.last else {
            return nil
        }
        let longSide = max(canvasWidth, canvasHeight)
        let arrowLength = max(max(10.0, longSide * 0.02), lineWidth * 3.0)
        var origin: (x: Double, y: Double)?
        for point in dense.reversed().prefix(200) {
            if hypot(point.x - last.x, point.y - last.y) > arrowLength * 0.5 {
                origin = point
                break
            }
        }
        guard let origin = origin else {
            return nil
        }
        let angle = atan2(last.y - origin.y, last.x - origin.x) + .pi
        return [
            (x: last.x + arrowLength * cos(angle - 0.45), y: last.y + arrowLength * sin(angle - 0.45)),
            last,
            (x: last.x + arrowLength * cos(angle + 0.45), y: last.y + arrowLength * sin(angle + 0.45)),
        ]
    }

    public static func markerBrushAlpha(alpha: Double, weight: Double) -> Double {
        let step = max(1.0, weight / 16.0)
        return min(1.0, alpha / max(1.0, weight / step) * 5.5)
    }

    public static func markerStamps(
        points: [(x: Double, y: Double)],
        weight: Double
    ) -> [(x: Double, y: Double)] {
        let step = max(1.0, weight / 16.0)
        var stamps: [(x: Double, y: Double)] = []
        for sample in densePoints(points) where stamps.last.map({ hypot(sample.x - $0.x, sample.y - $0.y) >= step }) ?? true {
            stamps.append(sample)
        }
        return stamps
    }
}
