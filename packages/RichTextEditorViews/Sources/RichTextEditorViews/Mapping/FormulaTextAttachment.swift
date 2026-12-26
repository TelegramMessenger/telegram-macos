import Colors; import Foundation; import LoomUI; import PlatformServices
import SwiftMath
#if canImport(MacPixels)
import MacPixels
#endif

@available(macOS 12, *)
final class FormulaTextAttachment: PlatformTextAttachment {
    let attachmentImage: AnyObject?
    private let bounds: CGRect

    init?(latex: String, fontSize: CGFloat, color: PlatformColor) {
        guard !latex.isEmpty, let formula = MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: .text),
              let pixels = formula.drawing.raster(scale: System.backingScale, color: color.sRGB)?.cgImage else { return nil }
        attachmentImage = LoomImage(pixels, size: formula.size).attachmentPicture
        bounds = CGRect(origin: CGPoint(x: 0, y: -formula.descent), size: formula.size)
    }

    func attachmentBounds(for _: [NSAttributedString.Key: Any]) -> CGRect { bounds }
}
