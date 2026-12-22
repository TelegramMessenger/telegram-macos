import Foundation
import PlatformServices

//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

public final class MTFont {

    let typeface: PlatformFormulaFont
    /** The size of this font in points. */
    public let fontSize:CGFloat
    let rawMathTable: NSDictionary
    private(set) var mathTable: MTFontMathTable?

    private static let latinModernURL = fontBundle.url(forResource: "latinmodern-math", withExtension: "otf")
    private static let latinModernMathTable = fontBundle.url(forResource: "latinmodern-math", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }

    private init(typeface: PlatformFormulaFont, size: CGFloat, rawMathTable: NSDictionary) {
        self.typeface = typeface
        self.fontSize = size
        self.rawMathTable = rawMathTable
        self.mathTable = MTFontMathTable(withFont: self, mathTable: rawMathTable)
    }

    convenience init?(fonts: PlatformFormulaFonts, size: CGFloat) {
        guard let url = MTFont.latinModernURL, let rawMathTable = MTFont.latinModernMathTable, let typeface = fonts.font(contentsOf: url) else { return nil }
        precondition(rawMathTable["version"] as? String == "1.3", "Invalid version of math table plist")
        self.init(typeface: typeface, size: size, rawMathTable: rawMathTable)
    }
    
    static var fontBundle:Bundle {
        if let resources = Bundle.main.resourceURL,
           let bundle = Bundle(url: resources.appendingPathComponent("SwiftMath_SwiftMath.bundle")) {
            return bundle
        }
        return Bundle.module
    }
    
    /** Returns a copy of this font but with a different size. */
    public func copy(withSize size: CGFloat) -> MTFont {
        MTFont(typeface: typeface, size: size, rawMathTable: rawMathTable)
    }
    
    func get(nameForGlyph glyph:UInt16) -> String {
        typeface.name(of: glyph)
    }
    
    func get(glyphWithName name:String) -> UInt16 {
        typeface.glyph(named: name)
    }

    func metrics(of glyph: UInt16) -> PlatformGlyphMetrics {
        typeface.metrics(of: glyph, size: fontSize)
    }

    func metrics(of text: String) -> PlatformGlyphMetrics {
        typeface.metrics(of: text, size: fontSize)
    }

    func width(of text: String) -> CGFloat {
        metrics(of: text).advance
    }
}

extension MTFont: MTMathTableFont {
    var unitsPerEm: CGFloat { CGFloat(typeface.unitsPerEm) }

    func horizontalAdvance(for glyph: UInt16) -> CGFloat {
        metrics(of: glyph).advance
    }
}
