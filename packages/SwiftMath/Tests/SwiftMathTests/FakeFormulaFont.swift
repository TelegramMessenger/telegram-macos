import Foundation
import PlatformServices

final class FakeFormulaFonts: PlatformFormulaFonts {
    private let letterWidth: CGFloat

    init(letterWidth: CGFloat = 0.5) { self.letterWidth = letterWidth }

    func font(contentsOf url: URL) -> PlatformFormulaFont? { FakeFormulaFont(letterWidth: letterWidth) }
}

private final class FakeFormulaFont: PlatformFormulaFont {
    private let letterWidth: CGFloat

    init(letterWidth: CGFloat) { self.letterWidth = letterWidth }

    func raster(_: PlatformFormulaDrawing, width _: Int, height _: Int, scale _: CGFloat, color _: PlatformColor) -> PlatformImage? { nil }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        let width = CGFloat(text.count) * letterWidth * size
        return PlatformGlyphMetrics(advance: width, bounds: CGRect(x: 0, y: -0.2 * size, width: width, height: 0.9 * size))
    }
}
