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
}
