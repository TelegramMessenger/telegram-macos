import Foundation

enum SvgShade {
    case solid(SIMD4<Float>), ramp(SvgRamp), texture(SvgTextureInk)

    var ink: SIMD4<Float>? { if case let .solid(ink) = self { ink } else { nil } }
    var isVisible: Bool { ink.map { $0.w > 0 } ?? true }
    var cost: Int {
        switch self {
        case .solid: 1
        case .ramp: 4
        case let .texture(ink): ink.cost
        }
    }

    static func tint(_ tint: SvgTint, opacity: Float) -> SvgShade { .solid(svgInk(tint, opacity)) }

    func color(_ column: Int, _ row: Int) -> SIMD4<Float> {
        switch self {
        case let .solid(ink): ink
        case let .ramp(ramp): ramp.color(column, row)
        case let .texture(ink): ink.color(column, row)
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
        var low = 0, high = stops.count
        while low < high {
            let middle = (low + high) / 2
            if stops[middle].offset <= place { low = middle + 1 } else { high = middle }
        }
        let after = stops[min(low, stops.count - 1)], before = stops[max(0, low - 1)], width = after.offset - before.offset
        let tint = width > 0 ? before.tint + (after.tint - before.tint) * Float((place - before.offset) / width) : before.tint
        return svgInk(tint, opacity)
    }

    private func ring(_ point: SvgPoint) -> Double? {
        let half = (point * way).sum() + radius * growth, rest = (point * point).sum() - radius * radius
        func fits(_ place: Double) -> Bool { radius + place * growth >= 0 }
        if abs(square) < 1e-12 {
            let place = rest / (2 * half)
            return half != 0 && fits(place) ? place : nil
        }
        let root = half * half - square * rest
        guard root >= 0 else { return nil }
        let first = (half + root.squareRoot()) / square, second = (half - root.squareRoot()) / square
        return [max(first, second), min(first, second)].first(where: fits)
    }
}
