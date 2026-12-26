import Foundation

public struct UniqueGiftGradientStop: Equatable {
    public let rgb: UInt32
    public let alpha: CGFloat
    public let location: CGFloat
}

public struct UniqueGiftGradientLayer: Equatable {
    public let ellipse: UniqueGiftEllipse
    public let clip: CGRect
    public let stops: [UniqueGiftGradientStop]
    public let glyphMask: [UniqueGiftPatternItem]?

    public static func == (lhs: UniqueGiftGradientLayer, rhs: UniqueGiftGradientLayer) -> Bool {
        return lhs.ellipse == rhs.ellipse && lhs.clip.hasSameOriginAndSize(as: rhs.clip) && lhs.stops == rhs.stops && lhs.glyphMask == rhs.glyphMask
    }
}

public struct UniqueGiftBackgroundLayers {
    public let bounds: CGRect
    public let cornerRadius: CGFloat
    public let fill: UInt32?
    public let gradients: [UniqueGiftGradientLayer]

    public init(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, hasGlyph: Bool, placeholder: Bool = false) {
        let bounds = CGRect(origin: CGPoint(), size: geometry.size)
        var gradients: [UniqueGiftGradientLayer] = []
        if !placeholder && !geometry.patternOnly {
            gradients.append(UniqueGiftGradientLayer(ellipse: geometry.gradientEllipse, clip: geometry.gradientFrame.overlap(with: bounds), stops: [UniqueGiftGradientStop(rgb: colors.center, alpha: 1.0, location: 0.0), UniqueGiftGradientStop(rgb: colors.edge, alpha: 1.0, location: 1.0)], glyphMask: nil))
        }
        if !placeholder && hasGlyph {
            let tintFrame = geometry.patternTintFrame
            let tintEllipse = UniqueGiftEllipse(center: geometry.patternCenter, radii: CGSize(width: tintFrame.size.width / 2.0, height: tintFrame.size.height / 2.0))
            let glyphMask = geometry.patternItems().filter { $0.frame.overlap(with: bounds).size.isDrawable }
            gradients.append(UniqueGiftGradientLayer(ellipse: tintEllipse, clip: tintFrame.overlap(with: bounds), stops: [UniqueGiftGradientStop(rgb: colors.pattern, alpha: UniqueGiftBackgroundGeometry.patternTintAlpha, location: 0.0), UniqueGiftGradientStop(rgb: colors.pattern, alpha: 0.0, location: 1.0)], glyphMask: glyphMask))
        }
        self.bounds = bounds
        self.cornerRadius = max(0.0, min(geometry.cornerRadius, min(bounds.size.width, bounds.size.height) / 2.0))
        self.fill = geometry.patternOnly ? nil : colors.edge
        self.gradients = gradients.filter { $0.ellipse.radii.isDrawable && $0.clip.size.isDrawable && $0.glyphMask?.isEmpty != true }
    }
}
