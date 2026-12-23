import Foundation

public enum DocumentFormulaMetrics {
    public static let fontSizeRange: ClosedRange<Double> = 1...256
    public static let presentationScale: Double = 1.12

    public struct PresentationMetrics: Equatable {
        public let width: Double
        public let height: Double
        public let ascent: Double
        public let descent: Double

        public init(width: Double, height: Double, ascent: Double, descent: Double) {
            self.width = width
            self.height = height
            self.ascent = ascent
            self.descent = descent
        }
    }

    public static func isValid(
        imageValid: Bool,
        imageHeight: Double,
        fontSize: Double,
        ascent: Double,
        descent: Double
    ) -> Bool {
        imageValid
            && imageHeight.isFinite
            && fontSize.isFinite
            && fontSizeRange.contains(fontSize)
            && ascent.isFinite
            && descent.isFinite
            && ascent >= 0
            && descent >= 0
            && ascent + descent <= imageHeight + 1
    }

    public static func presentationMetrics(
        targetFontSize: Double,
        baseFontSize: Double,
        imageWidth: Double,
        imageHeight: Double,
        ascent: Double,
        descent: Double
    ) -> PresentationMetrics? {
        guard targetFontSize.isFinite,
              fontSizeRange.contains(targetFontSize),
              baseFontSize.isFinite,
              baseFontSize > 0
        else {
            return nil
        }
        let scale = targetFontSize * presentationScale / baseFontSize
        return PresentationMetrics(
            width: imageWidth * scale,
            height: imageHeight * scale,
            ascent: ascent * scale,
            descent: descent * scale
        )
    }
}
