import Foundation
import Testing
@testable import SwiftMath

struct FontMathTableTests {
    @Test func fontCopiesScaleMetricsAndAccentPositions() throws {
        let original = try #require(MTFont(fonts: FakeFormulaFonts(), size: 20))
        for size: CGFloat in [12, 20, 27.5] {
            let font = original.copy(withSize: size)
            let b = font.typeface.glyph(named: "B")
            let plus = font.typeface.glyph(named: "plus")
            #expect(font.fontUnitsToPt(1000) == size)
            #expect(font.axisHeight == size / 4)
            #expect(abs(font.getTopAccentAdjustment(b) - 0.256 * size) < 0.00001)
            #expect(abs(font.getTopAccentAdjustment(plus) - 0.389 * size) < 0.00001)
        }
    }

    private func decodedTable(overriding fields: [String: Any]) throws -> MTMathTableData? {
        let url = try #require(MTFont.fontBundle.url(forResource: "latinmodern-math", withExtension: "plist"))
        let data = try Data(contentsOf: url)
        var table = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        table.merge(fields) { _, value in value }
        return MTMathTableData.decode(try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0))
    }

    @Test func explicitZeroIsNotAMissingAccent() throws {
        let data = try #require(try decodedTable(overriding: ["accents": ["plus": 0, "B": 500]]))
        let font = MTFont(typeface: FakeFormulaFont(), size: 20, mathTable: data)
        let plus = font.typeface.glyph(named: "plus")
        #expect(font.getTopAccentAdjustment(plus) == 0)
        let script = font.scaled(for: .script)
        #expect(script.getTopAccentAdjustment(plus) == 0)
        #expect(script.getTopAccentAdjustment(font.typeface.glyph(named: "B")) == 7)
    }

    @Test func rejectsUnknownVersionsAndIncompleteConstants() throws {
        #expect(try decodedTable(overriding: ["version": "0.0"]) == nil)
        #expect(try decodedTable(overriding: ["constants": ["AxisHeight": 250]]) == nil)
    }

    @Test func horizontalVariantsUseGlyphIDsInFontOrder() throws {
        let font = try #require(MTFont(fonts: FakeFormulaFonts(), size: 20))
        let arrow = font.typeface.glyph(named: "arrowboth")
        let letter = font.typeface.glyph(named: "B")
        let variants = font.getHorizontalVariantsForGlyph(arrow)
        #expect(variants == [arrow, font.typeface.glyph(named: "uni27F7")])
        #expect(font.getHorizontalVariantsForGlyph(letter) == [letter])
    }

    @Test func delimiterVariantsPreserveFontOrderAndAssembly() throws {
        let font = try #require(MTFont(fonts: FakeFormulaFonts(), size: 20))
        let left = font.typeface.glyph(named: "parenleft")
        #expect(font.getLargerGlyph(left) == font.typeface.glyph(named: "parenleft.v1"))
        #expect(font.getLargerGlyph(left, forDisplayStyle: true) == font.typeface.glyph(named: "parenleft.v4"))
        let parts = font.getVerticalGlyphAssembly(forGlyph: left)
        #expect(parts.map(\.isExtender) == [false, true, false])
        #expect(parts.map(\.glyph) == ["uni239D", "uni239C", "uni239B"].map { font.typeface.glyph(named: $0) })
    }
}
