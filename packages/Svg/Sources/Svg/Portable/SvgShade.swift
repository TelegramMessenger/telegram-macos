import Foundation

enum SvgShade {
    case solid(SIMD4<Float>), ramp(SvgRamp)

    var ink: SIMD4<Float>? { if case let .solid(ink) = self { ink } else { nil } }
    var isVisible: Bool { ink.map { $0.w > 0 } ?? true }

    static func tint(_ tint: SvgTint, opacity: Float) -> SvgShade { .solid(svgInk(tint, opacity)) }

    func color(_ column: Int, _ row: Int) -> SIMD4<Float> {
        switch self {
        case let .solid(ink): ink
        case let .ramp(ramp): ramp.color(column, row)
        }
    }
}

private func svgInk(_ tint: SvgTint, _ opacity: Float) -> SIMD4<Float> {
    let alpha = tint.w * opacity
    return SIMD4(tint.x * alpha, tint.y * alpha, tint.z * alpha, alpha)
}

struct SvgRamp {
    typealias Stop = (offset: Double, tint: SvgTint)

    enum Spread {
        case pad, reflect, again
    }

    enum Shape {
        case linear(from: SvgPoint, to: SvgPoint)
        case radial(center: SvgPoint, radius: Double, focus: SvgPoint, focusRadius: Double)
    }

    private let stops: [Stop], spread: Spread, opacity: Float
    private let origin: SvgPoint, across: SvgPoint, down: SvgPoint
    private let isRadial: Bool
    private let start: SvgPoint, way: SvgPoint, radius: Double, growth: Double, square: Double

    init?(_ shape: Shape, _ stops: [Stop], _ spread: Spread, opacity: Float, matrix: AffineTransform) {
        guard let back = matrix.inverted(), [back.m11, back.m12, back.m21, back.m22, back.tX, back.tY].allSatisfy(\.isFinite), !stops.isEmpty else { return nil }
        (self.stops, self.spread, self.opacity) = (stops, spread, opacity)
        (across, down) = (SvgPoint(Double(back.m11), Double(back.m12)), SvgPoint(Double(back.m21), Double(back.m22)))
        origin = SvgPoint(Double(back.tX), Double(back.tY)) + (across + down) / 2
        switch shape {
        case let .linear(from, to):
            (isRadial, start, way, radius, growth) = (false, from, to - from, 0, 0)
            square = (way * way).sum()
        case let .radial(center, radius, focus, focusRadius):
            (isRadial, start, way, self.radius, growth) = (true, focus, center - focus, focusRadius, radius - focusRadius)
            square = (way * way).sum() - growth * growth
        }
        guard square.isFinite, isRadial || square > 0 else { return nil }
    }

    func color(_ column: Int, _ row: Int) -> SIMD4<Float> {
        let point = origin + across * Double(column) + down * Double(row) - start
        guard var place = isRadial ? ring(point) : (point * way).sum() / square, place.isFinite else { return .zero }
        switch spread {
        case .pad: break
        case .again: place -= place.rounded(.down)
        case .reflect:
            place = abs(place).truncatingRemainder(dividingBy: 2)
            if place > 1 { place = 2 - place }
        }
        let before: Stop, after: Stop
        if stops.count == 2 {
            if place < stops[0].offset {
                return svgInk(stops[0].tint, opacity)
            } else if place >= stops[1].offset {
                return svgInk(stops[1].tint, opacity)
            }
            (before, after) = (stops[0], stops[1])
        } else {
            var low = 0, high = stops.count
            while low < high {
                let middle = (low &+ high) >> 1
                if stops[middle].offset <= place { low = middle &+ 1 } else { high = middle }
            }
            after = stops[min(low, stops.count - 1)]
            before = stops[max(0, low - 1)]
        }
        let width = after.offset - before.offset
        let tint = width > 0 ? before.tint + (after.tint - before.tint) * Float((place - before.offset) / width) : before.tint
        return svgInk(tint, opacity)
    }

    private func ring(_ point: SvgPoint) -> Double? {
        let half = (point * way).sum() + radius * growth, rest = (point * point).sum() - radius * radius
        @inline(__always) func fits(_ place: Double) -> Bool { radius + place * growth >= 0 }
        if abs(square) < 1e-12 {
            let place = rest / (2 * half)
            return half != 0 && fits(place) ? place : nil
        }
        let root = half * half - square * rest
        guard root >= 0 else { return nil }
        let sq = root.squareRoot()
        let first = (half + sq) / square, second = (half - sq) / square
        let hi = first >= second ? first : second, lo = first >= second ? second : first
        return fits(hi) ? hi : fits(lo) ? lo : nil
    }
}
