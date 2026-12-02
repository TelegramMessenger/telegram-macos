import Foundation
import CoreGraphics
import ColorPalette

func qrStudioSheetPalette(isDark: Bool) -> ColorPalette {
    return isDark ? darkPalette : dayClassicPalette
}

enum QrStudioSheetMetrics {
    static let iconSide: CGFloat = 30.0
    static let iconSpacing: CGFloat = 24.0
    static let iconInset: CGFloat = 7.0

    static func capsuleWidth(count: Int) -> CGFloat {
        let count = CGFloat(max(1, count))
        return self.iconInset * 2.0 + self.iconSide * count + self.iconSpacing * (count - 1.0)
    }
}
