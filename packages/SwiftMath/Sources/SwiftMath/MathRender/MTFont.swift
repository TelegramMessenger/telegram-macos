
import Foundation
import CoreText

//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

public class MTFont {

    let defaultCGFont: CGFont
    let ctFont: CTFont
    private(set) var mathTable: MTFontMathTable?
    let rawMathTable: NSDictionary

    /// Fallback font for characters not supported by the main math font.
    /// Defaults to the system font at the same size. This is particularly useful
    /// for rendering text in \text{} commands with characters outside the math font's coverage
    /// (e.g., Chinese, Japanese, Korean, emoji, etc.)
    public var fallbackFont: CTFont?

    private init(font: CGFont, size: CGFloat, table: NSDictionary) {
        defaultCGFont = font
        ctFont = CTFontCreateWithGraphicsFont(font, size, nil, nil)
        rawMathTable = table
        mathTable = MTFontMathTable(withFont: self, mathTable: table)
    }
    
    /// `MTFont(fontWithName:)` does not load the complete math font, it only has about half the glyphs of the full math font.
    /// In particular it does not have the math italic characters which breaks our variable rendering.
    /// So we first load a CGFont from the file and then convert it to a CTFont.
    convenience init(fontWithName name: String, size: CGFloat) {
        let bundle = MTFont.fontBundle
        let path = bundle.path(forResource: name, ofType: "otf")!
        let font = CGFont(CGDataProvider(filename: path)!)!
        let url = bundle.url(forResource: name, withExtension: "plist")!
        let table = NSDictionary(contentsOf: url)!
        let version = table["version"] as! String
        if version != "1.3" {
            NSException(name: NSExceptionName.internalInconsistencyException, reason: "Invalid version of math table plist: \(version)").raise()
        }
        self.init(font: font, size: size, table: table)
    }

    static var fontBundle: Bundle {
        if let resources = Bundle.main.resourceURL,
           let bundle = Bundle(url: resources.appendingPathComponent("SwiftMath_SwiftMath.bundle")) {
            return bundle
        }
        return Bundle.module
    }
    
    /** Returns a copy of this font but with a different size. */
    public func copy(withSize size: CGFloat) -> MTFont {
        MTFont(font: defaultCGFont, size: size, table: rawMathTable)
    }

    func get(nameForGlyph glyph: CGGlyph) -> String {
        defaultCGFont.name(for: glyph) as? String ?? ""
    }

    func get(glyphWithName name:String) -> CGGlyph {
        defaultCGFont.getGlyphWithGlyphName(name: name as CFString)
    }
    
    /** The size of this font in points. */
    public var fontSize: CGFloat { CTFontGetSize(ctFont) }
}

extension MTFont: MTMathTableFont {
    var unitsPerEm: CGFloat { CGFloat(defaultCGFont.unitsPerEm) }

    func horizontalAdvance(for glyph: UInt16) -> CGFloat {
        var glyph = glyph
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &glyph, &advance, 1)
        return advance.width
    }
}
