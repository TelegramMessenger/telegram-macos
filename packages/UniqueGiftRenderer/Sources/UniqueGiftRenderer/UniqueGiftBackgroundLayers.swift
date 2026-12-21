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
}

public struct UniqueGiftBackgroundLayers: Equatable {
    public let bounds: CGRect
    public let cornerRadius: CGFloat
    public let fill: UInt32?
    public let gradients: [UniqueGiftGradientLayer]

    public init(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, hasGlyph: Bool) {
        let bounds = CGRect(origin: .zero, size: geometry.size)
        var gradients: [UniqueGiftGradientLayer] = []
        if !geometry.patternOnly {
            gradients.append(UniqueGiftGradientLayer(ellipse: geometry.gradientEllipse, clip: geometry.gradientFrame.intersection(bounds), stops: [UniqueGiftGradientStop(rgb: colors.center, alpha: 1.0, location: 0.0), UniqueGiftGradientStop(rgb: colors.edge, alpha: 1.0, location: 1.0)], glyphMask: nil))
        }
        if hasGlyph {
            let tintFrame = geometry.patternTintFrame
            let tintEllipse = UniqueGiftEllipse(center: geometry.patternCenter, radii: CGSize(width: tintFrame.size.width / 2.0, height: tintFrame.size.height / 2.0))
            let glyphMask = geometry.patternItems().filter { $0.alpha > 0.0 && $0.frame.intersects(bounds) }.map { UniqueGiftPatternItem(frame: $0.frame, alpha: UniqueGiftBackgroundGeometry.patternGlyphAlpha * $0.alpha) }
            gradients.append(UniqueGiftGradientLayer(ellipse: tintEllipse, clip: tintFrame.intersection(bounds), stops: [UniqueGiftGradientStop(rgb: colors.pattern, alpha: UniqueGiftBackgroundGeometry.patternTintAlpha, location: 0.0), UniqueGiftGradientStop(rgb: colors.pattern, alpha: 0.0, location: 1.0)], glyphMask: glyphMask))
        }
        self.bounds = bounds
        self.cornerRadius = max(0.0, min(geometry.cornerRadius, min(bounds.width, bounds.height) / 2.0))
        self.fill = geometry.patternOnly ? nil : colors.edge
        self.gradients = gradients.filter { $0.ellipse.radii.width > 0.0 && $0.ellipse.radii.height > 0.0 && !$0.clip.isEmpty && $0.glyphMask?.isEmpty != true }
    }
}
