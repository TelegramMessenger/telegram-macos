import Foundation
import LoomCore
import SceneEffects

enum ChatRecordingBlobAppearance {
    static let maxLevel: CGFloat = 4.0
    static let levelSmoothing: CGFloat = 0.9
    static let centreScale: Float = 0.45
    static let restingPresence: CGFloat = 0.75
    static let presenceInDuration: Double = 0.35
    static let presenceOutDuration: Double = 0.15
    static let smoothness: Float = {
        let angle = 2.0 * Double.pi / Double(LiquidGlassShapesConstants.radialPointCount)
        return Float(((4.0 / 3.0) * tan(angle / 4.0)) / sin(angle / 2.0) / 2.0)
    }()

    static let goldenRatio: CGFloat = (1.0 + sqrt(5.0)) / 2.0
    static let outerWaveScales: ClosedRange<CGFloat> = (0.57 * 1.1) ... (CGFloat(centreScale) * goldenRatio * goldenRatio)

    static func side(centreDiameter: CGFloat) -> CGFloat { centreDiameter / CGFloat(centreScale) }

    static func appearance(mode: LiquidGlassRenderMode, isDarkAppearance: Bool) -> LiquidGlassShapesAppearance {
        return LiquidGlassShapesAppearance(
            layers: [
                LiquidGlassLayerStyle(alpha: 0.35, fill: 0.5, saturation: 0.0, matte: 0.0, rim: 0.3, refracts: true, plainAlpha: 0.15),
                LiquidGlassLayerStyle(alpha: 0.55, fill: 0.5, saturation: 0.0, matte: 0.0, rim: 0.3, refracts: true, plainAlpha: 0.30),
                LiquidGlassLayerStyle(alpha: 1.0, fill: 0.0, saturation: 1.0, matte: isDarkAppearance ? 0.82 : 0.685, rim: 0.3, refracts: true, plainAlpha: 1.0)
            ],
            shadowStrength: mode == .glass ? 0.07 : 0.0,
            shadowBlur: 6.0,
            shadowDrop: 2.0,
            rimWidth: 1.0,
            rimDarkAppearanceScale: 0.45,
            glassBand: 20.0,
            glassShift: 10.0
        )
    }

    static func overflow(side: CGFloat) -> CGFloat {
        let appearance = ChatRecordingBlobAppearance.appearance(mode: .glass, isDarkAppearance: false)
        let outlineReach = side * 0.5 * ChatRecordingBlobAppearance.outerWaveScales.upperBound * 1.05
        return ceil(max(0.0, outlineReach - side * 0.5) + CGFloat(appearance.shadowDrop + 3.0 * appearance.shadowBlur + appearance.rimWidth * 0.5))
    }

    static func radialParameters(outer: ChatRecordingBlobMotion?, middle: ChatRecordingBlobMotion?, size: Float, level: CGFloat, presence: CGFloat) -> LiquidGlassRadialParameters {
        let centre = LiquidGlassRadialShape.circle(scale: ChatRecordingBlobAppearance.centreScale)
        let scales = ChatRecordingBlobAppearance.outerWaveScales
        let outerScale = (scales.lowerBound + (scales.upperBound - scales.lowerBound) * level) * presence
        let middleScale = sqrt(CGFloat(ChatRecordingBlobAppearance.centreScale) * outerScale)
        return LiquidGlassRadialParameters(
            shapes: (
                outer?.radialShape(scale: outerScale) ?? centre,
                middle?.radialShape(scale: middleScale) ?? centre,
                centre
            ),
            size: size,
            smoothness: ChatRecordingBlobAppearance.smoothness
        )
    }
}

struct ChatRecordingBlobMotion {
    private var from = points(), to = points()
    private var duration: CGFloat = 1 / 0.9
    private var elapsed: CGFloat = 0
    private var peak: CGFloat = 0

    mutating func updateSpeedLevel(_ level: CGFloat) { peak = max(peak, level) }

    mutating func advance(by deltaTime: CGFloat) {
        elapsed += deltaTime
        while elapsed >= duration {
            elapsed -= duration
            from = to
            to = Self.points()
            duration = 1 / (0.9 + (4 - 0.9) * peak)
            peak = 0
        }
    }

    func radialShape(scale: CGFloat) -> LiquidGlassRadialShape {
        let progress = LoomGlassWaveModel.ease(max(0, min(1, elapsed / duration)))
        return LiquidGlassRadialShape(fromPoints: from, toPoints: to, progress: Float(progress), scale: Float(scale))
    }

    private static func points() -> LiquidGlassRadialPoints {
        let angle = 2 * CGFloat.pi / CGFloat(LiquidGlassShapesConstants.radialPointCount)
        let start = angle * CGFloat.random(in: 0 ..< 1)
        let minimum: CGFloat = 1 / 1.1
        let jitter = angle * 0.1
        func point(_ index: CGFloat) -> SIMD2<Float> {
            let radius = (minimum + CGFloat.random(in: 0 ..< 1) * (1 - minimum)) / 2
            let step = angle + angle * (jitter * CGFloat.random(in: 0 ..< 1) - jitter * 0.5)
            let phase = start + index * step
            return SIMD2(Float(sin(phase) * radius), Float(cos(phase) * radius))
        }
        return (point(0), point(1), point(2), point(3), point(4), point(5), point(6), point(7))
    }
}
