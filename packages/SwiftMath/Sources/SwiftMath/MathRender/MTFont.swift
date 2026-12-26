import Foundation
import PlatformServices

//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

struct MTFont {

    let typeface: PlatformFormulaFont
    /** The size of this font in points. */
    private(set) var fontSize: CGFloat
    let unitsPerEm: CGFloat
    let mathTable: MTMathTableData

    private static let latinModernURL = fontBundle.url(forResource: "latinmodern-math", withExtension: "otf")
    private static let latinModernMathTable = fontBundle.url(forResource: "latinmodern-math", withExtension: "plist")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(MTMathTableData.decode)

    init(typeface: PlatformFormulaFont, size: CGFloat, mathTable: MTMathTableData) {
        self.typeface = typeface
        self.fontSize = size
        self.mathTable = mathTable
        self.unitsPerEm = CGFloat(typeface.unitsPerEm)
    }

    init?(fonts: PlatformFormulaFonts, size: CGFloat) {
        guard let url = MTFont.latinModernURL, let mathTable = MTFont.latinModernMathTable, let typeface = fonts.font(contentsOf: url) else { return nil }
        self.init(typeface: typeface, size: size, mathTable: mathTable)
    }
    
    static var fontBundle:Bundle {
        if let resources = Bundle.main.resourceURL,
           let bundle = Bundle(url: resources.appendingPathComponent("SwiftMath_SwiftMath.bundle")) {
            return bundle
        }
        return Bundle.module
    }
    
    /** Returns a copy of this font but with a different size. */
    func copy(withSize size: CGFloat) -> MTFont {
        var copy = self
        copy.fontSize = size
        return copy
    }
    
    func scaled(for style: MTLineStyle) -> MTFont {
        let size: CGFloat
        switch style {
        case .display, .text:
            size = fontSize
        case .script:
            size = fontSize * scriptScaleDown
        case .scriptOfScript:
            size = fontSize * scriptScriptScaleDown
        }
        return copy(withSize: max(size, 6))
    }

    func metrics(of glyph: UInt16) -> PlatformGlyphMetrics {
        typeface.metrics(of: glyph, size: fontSize)
    }

    func metrics(of text: String) -> PlatformGlyphMetrics {
        typeface.metrics(of: text, size: fontSize)
    }
}
