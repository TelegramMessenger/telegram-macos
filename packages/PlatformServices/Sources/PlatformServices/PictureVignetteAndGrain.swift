import Foundation

struct PictureVignetteAndGrain: PictureFilter {
    private let bounds: CGRect
    private let size: SIMD2<Float>
    private let vignette: Float
    private let grain: Float
    private static let sine = sin(Float(1.425))
    private static let cosine = cos(Float(1.425))
    private var cell = SIMD2<Float>(repeating: .infinity)
    private var bottomLeft = SIMD2<Float>.zero
    private var bottomRight = SIMD2<Float>.zero
    private var topLeft = SIMD2<Float>.zero
    private var topRight = SIMD2<Float>.zero
    private var known = [(point: SIMD2<Float>, gradient: SIMD2<Float>)](repeating: (SIMD2(repeating: .nan), .zero), count: 16_384)

    init?(extent: CGRect, vignette: Double, grain: Double) {
        bounds = extent.normalized
        size = SIMD2(Float(bounds.size.width), Float(bounds.size.height))
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite,
              bounds.origin.x.isFinite, bounds.origin.y.isFinite, NSMaxX(bounds).isFinite, NSMaxY(bounds).isFinite else { return nil }
        self.vignette = Float(max(-1, min(1, vignette)))
        self.grain = Float(max(0, min(1, grain)))
    }

    mutating func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        guard pixel.w > 0, bounds.covers(CGPoint(x: x, y: y)) else { return .zero }
        let u = Float(x - bounds.origin.x) / size.x - 0.5
        let v = 1 - Float(y - bounds.origin.y) / size.y - 0.5
        var color = pixel / pixel.w
        if vignette != 0 {
            let distance = sqrt(u * u + v * v) / sqrt(0.5) * 0.7
            let power: Float = 1 / (1 - 0.62)
            let curve = distance > 0.5 ? 1 - pow(2 - 2 * distance, power) * 0.5 : pow(2 * distance, power) * 0.5
            let amount = curve * abs(vignette) * 0.645
            let exponent = 1 / (1 - amount)
            func shade(_ value: Float) -> Float {
                let tone = vignette < 0 ? 1 - value : value
                let shaded = pow(min(1, max(0, tone)), exponent) * (1 - amount * amount)
                return vignette < 0 ? 1 - shaded : shaded
            }
            color = SIMD4(shade(color.x), shade(color.y), shade(color.z), 1)
        }
        if grain > 0 {
            let luminance = min(1, max(0, color.x * 0.299 + color.y * 0.587 + color.z * 0.114))
            let t = min(1, luminance / 0.2)
            let base = min(1, max(0, 1 - t * t * (3 - 2 * t) + luminance))
            let weight = 1 - base * base * base * base
            if weight > 0 {
                let rotated = SIMD2(u * Self.cosine - v * Self.sine, u * Self.sine + v * Self.cosine)
                let noise = grainNoise((rotated + 0.5) * size / 2.3)
                color += noise * weight * grain * 0.04
            }
        }
        return SIMD4(min(1, max(0, color.x)), min(1, max(0, color.y)), min(1, max(0, color.z)), 1) * pixel.w
    }

    private mutating func gradient(_ point: SIMD2<Float>) -> SIMD2<Float> {
        let slot = abs(point.x) + abs(point.y) < 0x1p24 ? (Int(point.y) << 2 | Int(point.x) & 3) & 16_383 : 0
        if known[slot].point == point { return known[slot].gradient }
        func hash(_ x: Float, _ y: Float) -> Float { sin(x * 12.9898 + y * 78.233) * 43758.5453 }
        let lattice = (point + 0.5) / 256
        let value = hash(lattice.x, lattice.y) * 1.3647
        let permutation = (value - floor(value)) * 2 - 1
        let seed = hash(permutation, 0.5 / 256)
        let pair = SIMD2(seed, seed * 1.2154)
        let gradient = (pair - pair.rounded(.down)) * 8 - 5
        known[slot] = (point, gradient)
        return gradient
    }

    private mutating func grainNoise(_ position: SIMD2<Float>) -> Float {
        let next = position.rounded(.down)
        if next != cell {
            if next.x == cell.x, next.y == cell.y + 1 {
                bottomLeft = topLeft
                bottomRight = topRight
            } else {
                bottomLeft = gradient(next)
                bottomRight = gradient(next + SIMD2(1, 0))
            }
            topLeft = gradient(next + SIMD2(0, 1))
            topRight = gradient(next + 1)
            cell = next
        }
        let f = position - next
        let blend = f * f * f * (f * (f * 6 - 15) + 10)
        func row(_ left: SIMD2<Float>, _ right: SIMD2<Float>, _ y: Float) -> Float {
            let a = left.x * f.x + left.y * y
            let b = right.x * (f.x - 1) + right.y * y
            return a + (b - a) * blend.x
        }
        let lower = row(bottomLeft, bottomRight, f.y)
        return lower + (row(topLeft, topRight, f.y - 1) - lower) * blend.y
    }
}
