import Foundation

public struct PlatformPictureAdjustments {
    public var shadows = 0.0
    public var highlights = 0.0
    public var contrast = 0.0
    public var fade = 0.0
    public var saturation = 0.0
    public var exposure = 0.0
    public var warmth = 0.0
    public var vignette = 0.0
    public var shadowsTint = 0.0
    public var highlightsTint = 0.0
    public var shadowsColor = SIMD3<Double>()
    public var highlightsColor = SIMD3<Double>()

    public init() {}

    public var amounts: [Double] { [shadows, highlights, contrast, fade, saturation, exposure, warmth, vignette, shadowsTint, highlightsTint] }
    public var limitedAmounts: [Double] { amounts.map { max(-1, min(1, $0)) } }
    public var isNeutral: Bool { amounts.allSatisfy { abs($0) <= 0.005 } }
    public var isFinite: Bool { (amounts + [shadowsColor.sum(), highlightsColor.sum()]).allSatisfy(\.isFinite) }
}

struct PictureAdjustmentFilter {
    private typealias Ink = SIMD4<Float>
    private let origin: CGPoint
    private let size: SIMD2<Float>
    private let shadows, highlights, contrast, fade, saturation, exposure, warmth, vignette, shadowsTint, highlightsTint: Float
    private let shadowsColor, highlightsColor: SIMD4<Float>

    init?(extent: CGRect, _ values: PlatformPictureAdjustments) {
        let bounds = extent.normalized
        origin = bounds.origin
        size = SIMD2(Float(bounds.size.width), Float(bounds.size.height))
        guard values.isFinite, size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite, origin.x.isFinite, origin.y.isFinite else { return nil }
        let used = values.limitedAmounts.map { abs($0) > 0.005 ? Float($0) : 0 }
        (shadows, highlights, contrast, fade, saturation) = (used[0] * 0.55 + 1, used[1] * 0.75 + 1, used[2] * 0.3 + 1, used[3], used[4])
        (exposure, warmth, vignette, shadowsTint, highlightsTint) = (used[5] * 1.045, used[6] * 0.375, used[7] * 0.645, used[8] * 2, used[9] * 2)
        shadowsColor = SIMD4(SIMD3<Float>(values.shadowsColor), 0)
        highlightsColor = 1 - SIMD4(SIMD3<Float>(values.highlightsColor), 0)
    }

    private static func clamped(_ color: Ink) -> Ink { color.clamped(lowerBound: .zero, upperBound: .one) }
    private static func raised(_ c: Ink) -> Ink { ((-0.003671 * c + 0.3842) * c + 0.3764) * c + 0.2515 }
    private static func power(_ c: Ink, _ exponent: Float) -> Ink {
        Ink(pow(max(0, c.x), exponent), pow(max(0, c.y), exponent), pow(max(0, c.z), exponent), 0)
    }

    private func toned(_ color: Ink) -> Ink {
        let light = (color.x + color.y + color.z) * 0.3
        let dark = pow(light, 1 / shadows), bright = pow(1 - light, 1 / (2 - highlights))
        let shadow = min(1, max(0, dark - 0.76 * dark * dark - light))
        let highlight = min(0, max(-1, 1 - bright + 0.8 * bright * bright - light))
        let shifted = light > 0.00001 ? color * ((light + shadow + highlight) / light) : color
        let level = (light - 0.5) * 1.5 + 0.5, rest = 1 - level
        let lifted = shifted + (1 - shifted) * (level * level * level * (max(1, highlights) - 1))
        return lifted * (1 - rest * rest * rest * (1 - min(1, shadows)))
    }

    private func warmed(_ color: Ink) -> Ink {
        let light = 0.299 * color.x + 0.587 * color.y + 0.114 * color.z
        let amount = abs(warmth) * sin(light * 3.14159)
        let shift = (warmth > 0 ? SIMD3<Float>(0.1765, -0.1255, 0.0902) : SIMD3(0.0588, 0.1569, -0.1255)) * amount
        let y = light + shift.x, u = (color.z - light) / 1.772 + shift.y, v = (color.x - light) / 1.402 + shift.z
        return Ink(1.402 * v + y, y - 0.299 * 1.402 / 0.587 * v - 0.114 * 1.772 / 0.587 * u, 1.772 * u + y, 0)
    }

    func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        guard pixel.w > 0 else { return .zero }
        var color = Self.clamped(pixel / pixel.w)
        if shadows != 1 || highlights != 1 { color = toned(color) }
        if contrast != 1 { color = Self.clamped((color - 0.5) * contrast + 0.5) }
        if fade != 0 {
            let curve = ((-0.9772 * color + 1.708) * color - 0.1603) * color + 0.2878
            color += (curve - color) * (0.9 * fade)
        }
        if saturation != 0 {
            let gray = Ink(repeating: 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z)
            color = Self.clamped(gray + (color - gray) * (1 + (saturation > 0 ? saturation * 1.05 : saturation)))
        }
        if shadowsTint != 0 { color = Self.clamped(color + (Self.raised(color) - color) * shadowsColor * shadowsTint) }
        if highlightsTint != 0 { color = Self.clamped(color + (1 - Self.raised(1 - color) - color) * highlightsColor * highlightsTint) }
        if exposure != 0 { color = 1 - Self.power(1 - color, exposure > 0 ? 1 + exposure : 1 / (1 - exposure)) }
        if warmth != 0 { color = warmed(color) }
        if vignette != 0 {
            let u = Float(x - origin.x) / size.x - 0.5, v = Float(y - origin.y) / size.y - 0.5
            let distance = sqrt((u * u + v * v) * 2) * 0.7, exponent: Float = 1 / (1 - 0.62)
            let curve = distance > 0.5 ? 1 - pow(2 - 2 * distance, exponent) * 0.5 : pow(2 * distance, exponent) * 0.5
            let amount = curve * vignette
            color = Self.power(color, 1 / (1 - amount)) * (1 - amount * amount)
        }
        if pixel.w < 1 { color = Self.clamped(color) }
        color.w = 1
        return color * pixel.w
    }
}
