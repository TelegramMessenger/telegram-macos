import Foundation
import Testing
@testable import SwiftMath

struct FontMathTableTests {
    @Test func fontCopiesScaleMetricsAndAccentPositions() throws {
        let original = try #require(MTFontManager.manager.latinModernFont(withSize: 20))
        for size: CGFloat in [12, 20, 27.5] {
            let font = original.copy(withSize: size)
            let table = try #require(font.mathTable)
            let b = font.get(glyphWithName: "B")
            let plus = font.get(glyphWithName: "plus")
            #expect(table.fontUnitsToPt(1000) == size)
            #expect(table.axisHeight == size / 4)
            #expect(abs(table.getTopAccentAdjustment(b) - 0.256 * size) < 0.00001)
            #expect(abs(table.getTopAccentAdjustment(plus) - 0.389 * size) < 0.00001)
        }
    }

    @Test func explicitZeroIsNotAMissingAccent() throws {
        let font = try #require(MTFontManager.manager.latinModernFont(withSize: 20))
        let table = MTFontMathTable(withFont: font, mathTable: ["version": "1.3", "accents": ["plus": 0]])
        #expect(table.getTopAccentAdjustment(font.get(glyphWithName: "plus")) == 0)
    }

    @Test func horizontalVariantsUseGlyphIDsInFontOrder() throws {
        let font = try #require(MTFontManager.manager.latinModernFont(withSize: 20))
        let table = try #require(font.mathTable)
        let arrow = font.get(glyphWithName: "arrowboth")
        let letter = font.get(glyphWithName: "B")
        let variants = table.getHorizontalVariantsForGlyph(arrow).map { $0?.uint16Value }
        #expect(variants == [arrow, font.get(glyphWithName: "uni27F7")])
        #expect(table.getHorizontalVariantsForGlyph(letter) == [NSNumber(value: letter)])
    }

    @Test func delimiterVariantsPreserveFontOrderAndAssembly() throws {
        let font = try #require(MTFontManager.manager.latinModernFont(withSize: 20))
        let table = try #require(font.mathTable)
        let left = font.get(glyphWithName: "parenleft")
        #expect(table.getLargerGlyph(left) == font.get(glyphWithName: "parenleft.v1"))
        #expect(table.getLargerGlyph(left, forDisplayStyle: true) == font.get(glyphWithName: "parenleft.v4"))
        let parts = table.getVerticalGlyphAssembly(forGlyph: left)
        #expect(parts.map(\.isExtender) == [false, true, false])
        #expect(parts.map(\.glyph) == ["uni239D", "uni239C", "uni239B"].map { font.get(glyphWithName: $0) })
    }
}
