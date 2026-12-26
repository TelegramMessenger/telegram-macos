import Foundation
import PlatformServices

public struct MTMathRenderedFormula {
    public let drawing: PlatformFormulaDrawing
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat

    public var size: CGSize { drawing.size }
}

public enum MTMathRenderer {
    static let maximumRenderedDimension = CGFloat(8192)
    static let maximumRenderedArea = CGFloat(4096 * 1024)

    public static func render(latex: String, fontSize: CGFloat, mode: MTMathUILabelMode = .display, fonts: PlatformFormulaFonts = Platform.current.formulaFonts) -> MTMathRenderedFormula? {
        var error: NSError?
        guard let mathList = MTMathListBuilder.build(fromString: latex, error: &error), error == nil else {
            return nil
        }
        return render(mathList: mathList, fontSize: fontSize, mode: mode, fonts: fonts)
    }

    public static func renderForAuthoring(latex: String, fontSize: CGFloat, mode: MTMathUILabelMode = .display, fonts: PlatformFormulaFonts = Platform.current.formulaFonts) -> MTMathRenderedFormula? {
        guard let mathList = MTMathListBuilder.buildForAuthoring(fromString: latex) else {
            return nil
        }
        return render(mathList: mathList, fontSize: fontSize, mode: mode, fonts: fonts)
    }

    private static func render(mathList: MTMathList, fontSize: CGFloat, mode: MTMathUILabelMode, fonts: PlatformFormulaFonts) -> MTMathRenderedFormula? {
        guard let font = MTFont(fonts: fonts, size: fontSize) else {
            return nil
        }
        let style: MTLineStyle
        switch mode {
        case .display:
            style = .display
        case .text:
            style = .text
        }

        guard let displayList = MTTypesetter.createLineForMathList(mathList, font: font, style: style) else {
            return nil
        }

        let width = max(1.0, ceil(displayList.width))
        let height = max(1.0, ceil(displayList.ascent + displayList.descent))
        guard width.isFinite, height.isFinite, width <= maximumRenderedDimension, height <= maximumRenderedDimension, width * height <= maximumRenderedArea else {
            return nil
        }
        let size = CGSize(width: width, height: height)
        var marks: [PlatformFormulaMark] = []
        displayList.appendMarks(to: &marks, origin: CGPoint(), at: CGPoint(x: 0, y: displayList.descent))
        let drawing = PlatformFormulaDrawing(font: font.typeface, size: size, marks: marks)
        return MTMathRenderedFormula(drawing: drawing, width: displayList.width, ascent: displayList.ascent, descent: displayList.descent)
    }
}
