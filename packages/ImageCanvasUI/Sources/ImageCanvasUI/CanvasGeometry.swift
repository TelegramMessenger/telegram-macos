import Foundation
import TelegramRust

struct EditImageCanvasTransform {
    let size: CGSize
    let radians: CGFloat
    private let original: CGSize
    private let flipped: Bool
    private let cosine: CGFloat
    private let sine: CGFloat

    init(size: CGSize, angle: CGFloat, flipped: Bool) {
        let radians = angle * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        self.radians = radians
        original = size
        self.flipped = flipped
        self.cosine = cosine
        self.sine = sine
        self.size = CGSize(width: abs(size.width * cosine) + abs(size.height * sine),
                           height: abs(size.width * sine) + abs(size.height * cosine))
    }

    func apply(_ point: CGPoint) -> CGPoint {
        let centeredX = (flipped ? original.width - point.x : point.x) - original.width / 2
        let centeredY = point.y - original.height / 2
        return CGPoint(x: centeredX * cosine - centeredY * sine + size.width / 2,
                       y: centeredX * sine + centeredY * cosine + size.height / 2)
    }
}

enum CanvasVectorGeometry {
    private static func flatPoints(_ points: [CGPoint], prefix: [Double] = []) -> [Double] {
        var flat = prefix
        flat.reserveCapacity(prefix.count + points.count * 2)
        for point in points {
            flat.append(point.x)
            flat.append(point.y)
        }
        return flat
    }

    static func arrowHead(points: [CGPoint], lineWidth: Double, canvasSize: CGSize) -> [CGPoint]? {
        guard points.count >= 3 else { return nil }
        let input = flatPoints(points, prefix: [lineWidth, canvasSize.width, canvasSize.height])
        var out = [Double](repeating: 0, count: 6)
        guard telegram_canvas_strokes_arrow_head(0, input, input.count * 8, &out, 48) == TELEGRAM_RUST_DONE else { return nil }
        return [CGPoint(x: out[0], y: out[1]), CGPoint(x: out[2], y: out[3]), CGPoint(x: out[4], y: out[5])]
    }

    static func markerBrushAlpha(alpha: CGFloat, weight: CGFloat) -> CGFloat {
        let step = max(1.0, weight / 16.0)
        return min(1.0, alpha / max(1.0, weight / step) * 5.5)
    }

    static func markerStamps(points: [CGPoint], weight: Double) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let input = flatPoints(points)
        var out = [Double](repeating: 0, count: 1 + max(64, points.count * 12) * 2)
        guard telegram_canvas_strokes_marker_stamps(weight.bitPattern, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        let count = Int(out[0].bitPattern)
        if count * 2 + 1 > out.count {
            out = [Double](repeating: 0, count: 1 + count * 2)
            guard telegram_canvas_strokes_marker_stamps(weight.bitPattern, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        }
        return (0 ..< count).map { CGPoint(x: out[1 + $0 * 2], y: out[2 + $0 * 2]) }
    }
}
