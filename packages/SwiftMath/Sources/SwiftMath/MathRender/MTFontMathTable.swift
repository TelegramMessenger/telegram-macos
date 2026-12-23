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

final class MTMathTableData: Decodable {
    final class Constants: Decodable {
        let FractionNumeratorDisplayStyleShiftUp, FractionNumeratorShiftUp: Int
        let FractionDenominatorDisplayStyleShiftDown, FractionDenominatorShiftDown: Int
        let FractionNumDisplayStyleGapMin, FractionNumeratorGapMin: Int
        let FractionDenomDisplayStyleGapMin, FractionDenominatorGapMin, FractionRuleThickness: Int
        let StackTopDisplayStyleShiftUp, StackTopShiftUp, StackDisplayStyleGapMin, StackGapMin: Int
        let StackBottomDisplayStyleShiftDown, StackBottomShiftDown: Int
        let SuperscriptShiftUp, SuperscriptShiftUpCramped, SubscriptShiftDown: Int
        let SuperscriptBaselineDropMax, SubscriptBaselineDropMin, SuperscriptBottomMin: Int
        let SubscriptTopMax, SubSuperscriptGapMin, SuperscriptBottomMaxWithSubscript, SpaceAfterScript: Int
        let RadicalExtraAscender, RadicalRuleThickness, RadicalDisplayStyleVerticalGap, RadicalVerticalGap: Int
        let RadicalKernBeforeDegree, RadicalKernAfterDegree, RadicalDegreeBottomRaisePercent: Int
        let UpperLimitBaselineRiseMin, UpperLimitGapMin, LowerLimitGapMin, LowerLimitBaselineDropMin: Int
        let UnderbarVerticalGap, UnderbarRuleThickness, UnderbarExtraDescender: Int
        let OverbarVerticalGap, OverbarRuleThickness, OverbarExtraAscender: Int
        let AxisHeight, ScriptPercentScaleDown, ScriptScriptPercentScaleDown, AccentBaseHeight, MinConnectorOverlap: Int
    }

    struct Assembly: Decodable {
        struct Part: Decodable {
            let glyph: String
            let advance, startConnector, endConnector: Int
            let extender: Bool
        }
        let parts: [Part]
    }

    let version: String
    let constants: Constants
    let italic: [String: Int]
    let accents: [String: Int]
    let v_variants, h_variants: [String: [String]]
    let v_assembly: [String: Assembly]

    static func decode(_ data: Data) -> Self? {
        guard let table = try? PropertyListDecoder().decode(Self.self, from: data), table.version == "1.3" else { return nil }
        return table
    }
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
    private let mathTable: MTMathTableData

    init(withFont font: MTMathTableFont, mathTable: MTMathTableData) {
        self.font = font
        self.unitsPerEm = font.unitsPerEm
        self.fontSize = font.fontSize
        self.mathTable = mathTable
    }

    var muUnit: CGFloat { fontSize / 18 }

    func fontUnitsToPt(_ fontUnits: Int) -> CGFloat {
        CGFloat(fontUnits) * fontSize / unitsPerEm
    }

    private var constants: MTMathTableData.Constants { mathTable.constants }

    /// Math Font Metrics from the opentype specification
    // MARK: - Fractions
    var fractionNumeratorDisplayStyleShiftUp: CGFloat { fontUnitsToPt(constants.FractionNumeratorDisplayStyleShiftUp) }
    var fractionNumeratorShiftUp: CGFloat { fontUnitsToPt(constants.FractionNumeratorShiftUp) }
    var fractionDenominatorDisplayStyleShiftDown: CGFloat { fontUnitsToPt(constants.FractionDenominatorDisplayStyleShiftDown) }
    var fractionDenominatorShiftDown: CGFloat { fontUnitsToPt(constants.FractionDenominatorShiftDown) }
    var fractionNumeratorDisplayStyleGapMin: CGFloat { fontUnitsToPt(constants.FractionNumDisplayStyleGapMin) }
    var fractionNumeratorGapMin: CGFloat { fontUnitsToPt(constants.FractionNumeratorGapMin) }
    var fractionDenominatorDisplayStyleGapMin: CGFloat { fontUnitsToPt(constants.FractionDenomDisplayStyleGapMin) }
    var fractionDenominatorGapMin: CGFloat { fontUnitsToPt(constants.FractionDenominatorGapMin) }
    var fractionRuleThickness: CGFloat { fontUnitsToPt(constants.FractionRuleThickness) }
    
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
    var stackTopDisplayStyleShiftUp: CGFloat { fontUnitsToPt(constants.StackTopDisplayStyleShiftUp) }
    var stackTopShiftUp: CGFloat { fontUnitsToPt(constants.StackTopShiftUp) }
    var stackDisplayStyleGapMin: CGFloat { fontUnitsToPt(constants.StackDisplayStyleGapMin) }
    var stackGapMin: CGFloat { fontUnitsToPt(constants.StackGapMin) }
    var stackBottomDisplayStyleShiftDown: CGFloat { fontUnitsToPt(constants.StackBottomDisplayStyleShiftDown) }
    var stackBottomShiftDown: CGFloat { fontUnitsToPt(constants.StackBottomShiftDown) }
    
    // MARK: - super/sub scripts

    var superscriptShiftUp: CGFloat { fontUnitsToPt(constants.SuperscriptShiftUp) }
    var superscriptShiftUpCramped: CGFloat { fontUnitsToPt(constants.SuperscriptShiftUpCramped) }
    var subscriptShiftDown: CGFloat { fontUnitsToPt(constants.SubscriptShiftDown) }
    var superscriptBaselineDropMax: CGFloat { fontUnitsToPt(constants.SuperscriptBaselineDropMax) }
    var subscriptBaselineDropMin: CGFloat { fontUnitsToPt(constants.SubscriptBaselineDropMin) }
    var superscriptBottomMin: CGFloat { fontUnitsToPt(constants.SuperscriptBottomMin) }
    var subscriptTopMax: CGFloat { fontUnitsToPt(constants.SubscriptTopMax) }
    var subSuperscriptGapMin: CGFloat { fontUnitsToPt(constants.SubSuperscriptGapMin) }
    var superscriptBottomMaxWithSubscript: CGFloat { fontUnitsToPt(constants.SuperscriptBottomMaxWithSubscript) }

    var spaceAfterScript: CGFloat { fontUnitsToPt(constants.SpaceAfterScript) }

    // MARK: - radicals
    var radicalExtraAscender: CGFloat { fontUnitsToPt(constants.RadicalExtraAscender) }
    var radicalRuleThickness: CGFloat { fontUnitsToPt(constants.RadicalRuleThickness) }
    var radicalDisplayStyleVerticalGap: CGFloat { fontUnitsToPt(constants.RadicalDisplayStyleVerticalGap) }
    var radicalVerticalGap: CGFloat { fontUnitsToPt(constants.RadicalVerticalGap) }
    var radicalKernBeforeDegree: CGFloat { fontUnitsToPt(constants.RadicalKernBeforeDegree) }
    var radicalKernAfterDegree: CGFloat { fontUnitsToPt(constants.RadicalKernAfterDegree) }
    var radicalDegreeBottomRaisePercent: CGFloat { CGFloat(constants.RadicalDegreeBottomRaisePercent) / 100 }

    // MARK: - Limits
    var upperLimitBaselineRiseMin: CGFloat { fontUnitsToPt(constants.UpperLimitBaselineRiseMin) }
    var upperLimitGapMin: CGFloat { fontUnitsToPt(constants.UpperLimitGapMin) }
    var lowerLimitGapMin: CGFloat { fontUnitsToPt(constants.LowerLimitGapMin) }
    var lowerLimitBaselineDropMin: CGFloat { fontUnitsToPt(constants.LowerLimitBaselineDropMin) }

    // MARK: - Underline
    var underbarVerticalGap: CGFloat { fontUnitsToPt(constants.UnderbarVerticalGap) }
    var underbarRuleThickness: CGFloat { fontUnitsToPt(constants.UnderbarRuleThickness) }
    var underbarExtraDescender: CGFloat { fontUnitsToPt(constants.UnderbarExtraDescender) }

    // MARK: - Overline
    var overbarVerticalGap: CGFloat { fontUnitsToPt(constants.OverbarVerticalGap) }
    var overbarRuleThickness: CGFloat { fontUnitsToPt(constants.OverbarRuleThickness) }
    var overbarExtraAscender: CGFloat { fontUnitsToPt(constants.OverbarExtraAscender) }

    // MARK: - Constants

    var axisHeight: CGFloat { fontUnitsToPt(constants.AxisHeight) }
    var scriptScaleDown: CGFloat { CGFloat(constants.ScriptPercentScaleDown) / 100 }
    var scriptScriptScaleDown: CGFloat { CGFloat(constants.ScriptScriptPercentScaleDown) / 100 }

    // MARK: - Accent

    var accentBaseHeight: CGFloat { fontUnitsToPt(constants.AccentBaseHeight) }
    
    // MARK: - Variants
    
    func getVerticalVariantsForGlyph(_ glyph: UInt16) -> [UInt16] {
        variants(for: glyph, in: mathTable.v_variants)
    }

    func getHorizontalVariantsForGlyph(_ glyph: UInt16) -> [UInt16] {
        variants(for: glyph, in: mathTable.h_variants)
    }

    private func variants(for glyph: UInt16, in variants: [String: [String]]) -> [UInt16] {
        guard let font else { return [glyph] }
        let name = font.get(nameForGlyph: glyph)
        guard let names = variants[name], !names.isEmpty else { return [font.get(glyphWithName: name)] }
        return names.map { font.get(glyphWithName: $0) }
    }

    func getLargerGlyph(_ glyph: UInt16, forDisplayStyle: Bool = false) -> UInt16 {
        guard let font else { return glyph }
        let name = font.get(nameForGlyph: glyph)
        guard let names = mathTable.v_variants[name], !names.isEmpty else { return glyph }

        if !forDisplayStyle {
            guard let next = names.first(where: { $0 != name }) else { return glyph }
            return font.get(glyphWithName: next)
        }

        let count = names.count
        let targetIndex = count <= 2 ? count - 1 : min(count - 2, Int(Double(count) * 0.6))
        return font.get(glyphWithName: names[targetIndex])
    }

    func getItalicCorrection(_ glyph: UInt16) -> CGFloat {
        guard let font, let value = mathTable.italic[font.get(nameForGlyph: glyph)] else { return 0 }
        return fontUnitsToPt(value)
    }

    func getTopAccentAdjustment(_ glyph: UInt16) -> CGFloat {
        guard let font else { return 0 }
        if let value = mathTable.accents[font.get(nameForGlyph: glyph)] { return fontUnitsToPt(value) }
        return font.horizontalAdvance(for: glyph) / 2
    }

    var minConnectorOverlap: CGFloat { fontUnitsToPt(constants.MinConnectorOverlap) }

    func getVerticalGlyphAssembly(forGlyph glyph: UInt16) -> [GlyphPart] {
        guard let font, let assembly = mathTable.v_assembly[font.get(nameForGlyph: glyph)] else { return [] }
        return assembly.parts.map { part in
            GlyphPart(
                glyph: font.get(glyphWithName: part.glyph),
                fullAdvance: fontUnitsToPt(part.advance),
                startConnectorLength: fontUnitsToPt(part.startConnector),
                endConnectorLength: fontUnitsToPt(part.endConnector),
                isExtender: part.extender
            )
        }
    }
}
