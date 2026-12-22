//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation

protocol MTMathTableFont: AnyObject {
    var fontSize: CGFloat { get }
    var unitsPerEm: CGFloat { get }
    func get(nameForGlyph glyph: UInt16) -> String
    func get(glyphWithName name: String) -> UInt16
    func horizontalAdvance(for glyph: UInt16) -> CGFloat
}

struct GlyphPart {
    /// The glyph that represents this part
    let glyph: UInt16

    /// Full advance width/height for this part, in the direction of the extension in points.
    let fullAdvance: CGFloat

    /// Advance width/ height of the straight bar connector material at the beginning of the glyph in points.
    let startConnectorLength: CGFloat

    /// Advance width/ height of the straight bar connector material at the end of the glyph in points.
    let endConnectorLength: CGFloat

    /// If this part is an extender. If set, the part can be skipped or repeated.
    let isExtender: Bool
}

/** This class represents the Math table of an open type font.
 
 The math table is documented here: https://www.microsoft.com/typography/otspec/math.htm
 
 How the constants in this class affect the display is documented here:
 http://www.tug.org/TUGboat/tb30-1/tb94vieth.pdf

 Note: We don't parse the math table from the open type font. Rather we parse it
 in python and convert it to a .plist file which is easily consumed by this class.
 This approach is preferable to spending an inordinate amount of time figuring out
 how to parse the returned NSData object using the open type rules.
 
 Remark: This class is not meant to be used outside of this library.
 */
final class MTFontMathTable {
    private weak var font: MTMathTableFont?
    private let unitsPerEm: CGFloat
    private let fontSize: CGFloat
    private let mathTable: NSDictionary

    init(withFont font: MTMathTableFont, mathTable: NSDictionary) {
        self.font = font
        self.unitsPerEm = font.unitsPerEm
        self.fontSize = font.fontSize
        self.mathTable = mathTable
    }

    var muUnit: CGFloat { fontSize / 18 }

    func fontUnitsToPt(_ fontUnits: Int) -> CGFloat {
        CGFloat(fontUnits) * fontSize / unitsPerEm
    }

    func constantFromTable(_ constName:String) -> CGFloat {
        let consts = mathTable["constants"] as! NSDictionary?
        let val = consts![constName] as! NSNumber?
        return fontUnitsToPt(val!.intValue)
    }
    
    func percentFromTable(_ percentName:String) -> CGFloat {
        let consts = mathTable["constants"] as! NSDictionary?
        let val = consts![percentName] as! NSNumber?
        return CGFloat(val!.floatValue) / 100
    }
    
    /// Math Font Metrics from the opentype specification
    // MARK: - Fractions
    var fractionNumeratorDisplayStyleShiftUp:CGFloat { constantFromTable("FractionNumeratorDisplayStyleShiftUp") }          // \sigma_8 in TeX
    var fractionNumeratorShiftUp:CGFloat { constantFromTable("FractionNumeratorShiftUp") }                      // \sigma_9 in TeX
    var fractionDenominatorDisplayStyleShiftDown:CGFloat { constantFromTable("FractionDenominatorDisplayStyleShiftDown") }      // \sigma_11 in TeX
    var fractionDenominatorShiftDown:CGFloat { constantFromTable("FractionDenominatorShiftDown") }                  // \sigma_12 in TeX
    var fractionNumeratorDisplayStyleGapMin:CGFloat { constantFromTable("FractionNumDisplayStyleGapMin") }           // 3 * \xi_8 in TeX
    var fractionNumeratorGapMin:CGFloat { constantFromTable("FractionNumeratorGapMin") }                       // \xi_8 in TeX
    var fractionDenominatorDisplayStyleGapMin:CGFloat { constantFromTable("FractionDenomDisplayStyleGapMin") }         // 3 * \xi_8 in TeX
    var fractionDenominatorGapMin:CGFloat { constantFromTable("FractionDenominatorGapMin") }                     // \xi_8 in TeX
    var fractionRuleThickness:CGFloat { constantFromTable("FractionRuleThickness") }                         // \xi_8 in TeX
    
    // MARK: - Non-standard
    /// FractionDelimiterSize and FractionDelimiterDisplayStyleSize are not constants
    /// specified in the OpenType Math specification. Rather these are proposed LuaTeX extensions
    /// for the TeX parameters \sigma_20 (delim1) and \sigma_21 (delim2). Since these do not
    /// exist in the fonts that we have, we use the same approach as LuaTeX and use the fontSize
    /// to determine these values. The constants used match the metrics values of the original TeX fonts.
    /// Note: An alternative approach is to use DelimitedSubFormulaMinHeight for \sigma21 and use a factor
    /// of 2 to get \sigma 20 as proposed in Vieth paper.
    /// The XeTeX implementation sets \sigma21 = fontSize and \sigma20 = DelimitedSubFormulaMinHeight which
    /// will produce smaller delimiters.
    /// Of all the approaches we've implemented LuaTeX's approach since it mimics LaTeX most accurately.
    var fractionDelimiterSize: CGFloat { 1.01 * fontSize }

    /// Modified constant from 2.4 to 2.39 for better visual appearance.
    var fractionDelimiterDisplayStyleSize: CGFloat { 2.39 * fontSize }

    // MARK: - Stacks
    var stackTopDisplayStyleShiftUp:CGFloat { constantFromTable("StackTopDisplayStyleShiftUp")  }                   // \sigma_8 in TeX
    var stackTopShiftUp:CGFloat { constantFromTable("StackTopShiftUp")  }                               // \sigma_10 in TeX
    var stackDisplayStyleGapMin:CGFloat { constantFromTable("StackDisplayStyleGapMin")  }                       // 7 \xi_8 in TeX
    var stackGapMin:CGFloat { constantFromTable("StackGapMin")  }                                   // 3 \xi_8 in TeX
    var stackBottomDisplayStyleShiftDown:CGFloat { constantFromTable("StackBottomDisplayStyleShiftDown")  }              // \sigma_11 in TeX
    var stackBottomShiftDown:CGFloat { constantFromTable("StackBottomShiftDown")  } // \sigma_12 in TeX
    
    // MARK: - super/sub scripts

    var superscriptShiftUp:CGFloat { constantFromTable("SuperscriptShiftUp")  }                            // \sigma_13, \sigma_14 in TeX
    var superscriptShiftUpCramped:CGFloat { constantFromTable("SuperscriptShiftUpCramped")  }                     // \sigma_15 in TeX
    var subscriptShiftDown:CGFloat { constantFromTable("SubscriptShiftDown")  }                            // \sigma_16, \sigma_17 in TeX
    var superscriptBaselineDropMax:CGFloat { constantFromTable("SuperscriptBaselineDropMax")  }                    // \sigma_18 in TeX
    var subscriptBaselineDropMin:CGFloat { constantFromTable("SubscriptBaselineDropMin")  }                      // \sigma_19 in TeX
    var superscriptBottomMin:CGFloat { constantFromTable("SuperscriptBottomMin")  }                          // 1/4 \sigma_5 in TeX
    var subscriptTopMax:CGFloat { constantFromTable("SubscriptTopMax")  }                               // 4/5 \sigma_5 in TeX
    var subSuperscriptGapMin:CGFloat { constantFromTable("SubSuperscriptGapMin")  }                          // 4 \xi_8 in TeX
    var superscriptBottomMaxWithSubscript:CGFloat { constantFromTable("SuperscriptBottomMaxWithSubscript")  }             // 4/5 \sigma_5 in TeX

    var spaceAfterScript:CGFloat { constantFromTable("SpaceAfterScript")  }

    // MARK: - radicals
    var radicalExtraAscender:CGFloat { constantFromTable("RadicalExtraAscender")  }                          // \xi_8 in Tex
    var radicalRuleThickness:CGFloat { constantFromTable("RadicalRuleThickness")  }                          // \xi_8 in Tex
    var radicalDisplayStyleVerticalGap:CGFloat { constantFromTable("RadicalDisplayStyleVerticalGap")  }                // \xi_8 + 1/4 \sigma_5 in Tex
    var radicalVerticalGap:CGFloat { constantFromTable("RadicalVerticalGap")  }                            // 5/4 \xi_8 in Tex
    var radicalKernBeforeDegree:CGFloat { constantFromTable("RadicalKernBeforeDegree")  }                       // 5 mu in Tex
    var radicalKernAfterDegree:CGFloat { constantFromTable("RadicalKernAfterDegree")  }                        // -10 mu in Tex
    var radicalDegreeBottomRaisePercent:CGFloat { percentFromTable("RadicalDegreeBottomRaisePercent")  }               // 60% in Tex

    // MARK: - Limits
    var upperLimitBaselineRiseMin:CGFloat { constantFromTable("UpperLimitBaselineRiseMin")  }                     // \xi_11 in TeX
    var upperLimitGapMin:CGFloat { constantFromTable("UpperLimitGapMin")  }                              // \xi_9 in TeX
    var lowerLimitGapMin:CGFloat { constantFromTable("LowerLimitGapMin")  }                              // \xi_10 in TeX
    var lowerLimitBaselineDropMin:CGFloat { constantFromTable("LowerLimitBaselineDropMin")  }                     // \xi_12 in TeX

    // MARK: - Underline
    var underbarVerticalGap:CGFloat { constantFromTable("UnderbarVerticalGap")  }                           // 3 \xi_8 in TeX
    var underbarRuleThickness:CGFloat { constantFromTable("UnderbarRuleThickness")  }                         // \xi_8 in TeX
    var underbarExtraDescender:CGFloat { constantFromTable("UnderbarExtraDescender")  }                        // \xi_8 in TeX

    // MARK: - Overline
    var overbarVerticalGap:CGFloat { constantFromTable("OverbarVerticalGap")  }                            // 3 \xi_8 in TeX
    var overbarRuleThickness:CGFloat { constantFromTable("OverbarRuleThickness")  }                          // \xi_8 in TeX
    var overbarExtraAscender:CGFloat { constantFromTable("OverbarExtraAscender")  }                          // \xi_8 in TeX

    // MARK: - Constants

    var axisHeight:CGFloat { constantFromTable("AxisHeight")  }                                    // \sigma_22 in TeX
    var scriptScaleDown:CGFloat { percentFromTable("ScriptPercentScaleDown")  }
    var scriptScriptScaleDown:CGFloat { percentFromTable("ScriptScriptPercentScaleDown")  }

    // MARK: - Accent

    var accentBaseHeight:CGFloat { constantFromTable("AccentBaseHeight")  } // \fontdimen5 in TeX (x-height)
    
    // MARK: - Variants
    
    func getVerticalVariantsForGlyph(_ glyph: UInt16) -> [NSNumber?] {
        variants(for: glyph, in: "v_variants")
    }

    func getHorizontalVariantsForGlyph(_ glyph: UInt16) -> [NSNumber?] {
        variants(for: glyph, in: "h_variants")
    }

    private func variants(for glyph: UInt16, in key: String) -> [NSNumber?] {
        guard let font else { return [NSNumber(value: glyph)] }
        let name = font.get(nameForGlyph: glyph)
        guard let variants = mathTable[key] as? NSDictionary,
              let names = variants[name] as? [String], !names.isEmpty else {
            return [NSNumber(value: font.get(glyphWithName: name))]
        }
        return names.map { NSNumber(value: font.get(glyphWithName: $0)) }
    }

    func getLargerGlyph(_ glyph: UInt16, forDisplayStyle: Bool = false) -> UInt16 {
        guard let font else { return glyph }
        let name = font.get(nameForGlyph: glyph)
        guard let variants = mathTable["v_variants"] as? NSDictionary,
              let names = variants[name] as? [String], !names.isEmpty else { return glyph }

        if !forDisplayStyle {
            guard let next = names.first(where: { $0 != name }) else { return glyph }
            return font.get(glyphWithName: next)
        }

        let count = names.count
        let targetIndex: Int
        if count <= 2 {
            targetIndex = count - 1
        } else if count <= 4 {
            targetIndex = count - 2
        } else {
            targetIndex = min(count - 2, Int(Double(count) * 0.6))
        }
        return font.get(glyphWithName: names[targetIndex])
    }

    func getItalicCorrection(_ glyph: UInt16) -> CGFloat {
        guard let font, let italics = mathTable["italic"] as? NSDictionary,
              let value = italics[font.get(nameForGlyph: glyph)] as? NSNumber else { return 0 }
        return fontUnitsToPt(value.intValue)
    }

    func getTopAccentAdjustment(_ glyph: UInt16) -> CGFloat {
        guard let font else { return 0 }
        if let accents = mathTable["accents"] as? NSDictionary,
           let value = accents[font.get(nameForGlyph: glyph)] as? NSNumber {
            return fontUnitsToPt(value.intValue)
        }
        return font.horizontalAdvance(for: glyph) / 2
    }

    var minConnectorOverlap: CGFloat { constantFromTable("MinConnectorOverlap") }

    func getVerticalGlyphAssembly(forGlyph glyph: UInt16) -> [GlyphPart] {
        guard let font, let assemblies = mathTable["v_assembly"] as? NSDictionary,
              let assembly = assemblies[font.get(nameForGlyph: glyph)] as? NSDictionary,
              let parts = assembly["parts"] as? [NSDictionary] else { return [] }
        var result: [GlyphPart] = []
        for part in parts {
            guard let name = part["glyph"] as? String, let advance = part["advance"] as? NSNumber,
                  let start = part["startConnector"] as? NSNumber, let end = part["endConnector"] as? NSNumber,
                  let extender = part["extender"] as? NSNumber else { return [] }
            result.append(GlyphPart(
                glyph: font.get(glyphWithName: name),
                fullAdvance: fontUnitsToPt(advance.intValue),
                startConnectorLength: fontUnitsToPt(start.intValue),
                endConnectorLength: fontUnitsToPt(end.intValue),
                isExtender: extender.boolValue
            ))
        }
        return result
    }
}
