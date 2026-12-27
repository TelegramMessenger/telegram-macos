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
