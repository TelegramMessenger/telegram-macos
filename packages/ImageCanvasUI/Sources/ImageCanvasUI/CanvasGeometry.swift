import Foundation
import TelegramRust

struct CanvasTransform: Equatable, Sendable {
    let width: Double
    let height: Double
    let radians: Double
    private let originalWidth: Double
    private let originalHeight: Double
    private let flipped: Bool
    private let cosine: Double
    private let sine: Double

    init(width: Double, height: Double, angle: Double, flipped: Bool) {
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

    func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        let centeredX = (flipped ? originalWidth - x : x) - originalWidth / 2
        let centeredY = y - originalHeight / 2
        return (
            centeredX * cosine - centeredY * sine + width / 2,
            centeredX * sine + centeredY * cosine + height / 2
        )
    }
}

enum CanvasVectorGeometry {
    static func midPoint(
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

    private static func flatPoints(_ points: [(x: Double, y: Double)], prefix: [Double] = []) -> [Double] {
        var flat = prefix
        flat.reserveCapacity(prefix.count + points.count * 2)
        for point in points {
            flat.append(point.x)
            flat.append(point.y)
        }
        return flat
    }

    static func arrowHead(points: [(x: Double, y: Double)], lineWidth: Double, canvasWidth: Double, canvasHeight: Double) -> [(x: Double, y: Double)]? {
        guard points.count >= 3 else { return nil }
        let input = flatPoints(points, prefix: [lineWidth, canvasWidth, canvasHeight])
        var out = [Double](repeating: 0, count: 6)
        guard telegram_canvas_strokes_arrow_head(0, input, input.count * 8, &out, 48) == TELEGRAM_RUST_DONE else { return nil }
        return [(x: out[0], y: out[1]), (x: out[2], y: out[3]), (x: out[4], y: out[5])]
    }

    static func markerBrushAlpha(alpha: Double, weight: Double) -> Double {
        let step = max(1.0, weight / 16.0)
        return min(1.0, alpha / max(1.0, weight / step) * 5.5)
    }

    static func markerStamps(points: [(x: Double, y: Double)], weight: Double) -> [(x: Double, y: Double)] {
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
