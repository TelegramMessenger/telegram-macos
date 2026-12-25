import FontFixtures
import Foundation
import PlatformServices
import XCTest

final class OpenTypeFontTests: XCTestCase {
    private static let joiner = "\u{200D}"
    private let marks = ["\u{301}", "\u{302}", "\u{303}", "\u{304}"]

    private func font(_ bytes: [UInt8]) -> OpenTypeFont? {
        OpenTypeFace.faces { $0 >= 0 && $1 > 0 && $0 + $1 <= bytes.count ? Array(bytes[$0..<$0 + $1]) : nil }.first.flatMap(OpenTypeFont.init)
    }

    private func marked(_ change: (inout TestFont) -> Void) throws -> OpenTypeFont {
        var font = TestFont(family: "Marks", postScript: "Marks", advance: 500)
        for scalar in "a\u{301}\u{302}\u{303}\u{304}".unicodeScalars { font.add(scalar) }
        for part in ["x", "y", "z"] { font.addPart(part) }
        change(&font)
        return try XCTUnwrap(self.font(font.bytes()))
    }

    private func couples() -> TestFont {
        let joiner = Self.joiner, people = ["👩", "👨"], left = people.map { $0 + "left" }, right = people.map { $0 + "right" }
        var font = TestFont(family: "Segoe UI Emoji", postScript: "SegoeUIEmoji", advance: 1000)
        for scalar in "👩👨❤\u{200D}".unicodeScalars { font.add(scalar) }
        for part in left + right + ["heart"] { font.addPart(part) }
        font.replace([people, [joiner]], after: [["❤"], [joiner], people], [(0, zip(people, left).map { ([$0, joiner], $1) })])
        font.replace(before: [left], [["❤"], [joiner], people], [(0, [(["❤"], "heart")]), (1, zip(people, right).map { ([joiner, $0], $1) })])
        font.adjust([left], after: [["heart"]], [(0, ["👩left": -1000, "👨left": -1000])])
        font.adjust(before: [left], [["heart"]], after: [right], [(0, ["heart": -900])])
        font.adjust(before: [["heart"]], [right], [(0, ["👩right": 20, "👨right": 40])])
        return font
    }

    func testACoupleIsDrawnFromPartsThatLieOnEachOther() throws {
        let font = try XCTUnwrap(font(couples().bytes()))
        let couple = try XCTUnwrap(font.shape("👩‍❤️‍👨"))
        XCTAssertEqual(couple.glyphs, [5, 9, 8])
        XCTAssertEqual(couple.width, 1.14, accuracy: 0.0001)
        XCTAssertEqual(couple.glyphs.map { font.glyphNames[Int($0)] }, ["silhouette.5", "silhouette.9", "silhouette.8"])
        XCTAssertEqual(font.shape("👨‍❤‍👩")?.glyphs, [6, 9, 7])
        XCTAssertEqual(font.shape("👨‍❤‍👩")?.width ?? 0, 1.12, accuracy: 0.0001)
        XCTAssertEqual(font.shape("👩‍❤️")?.glyphs, [1, 3])
        XCTAssertEqual(font.shape("👩‍❤️")?.width, 2)
        XCTAssertEqual(font.shape("👩‍👨")?.glyphs, [1, 2])
    }

    func testARuleReadsItsNeighboursInOrderAndSkipsInvisibleCharacters() throws {
        let font = try marked { $0.replace(before: [["\u{301}"], ["a"]], [["\u{302}"]], after: [["\u{303}"], ["\u{304}"]], [(0, [(["\u{302}"], "x")])]) }
        XCTAssertEqual(font.shape("a\u{301}\u{302}\u{303}\u{304}")?.glyphs, [1, 2, 6, 4, 5])
        XCTAssertEqual(font.shape("a\u{FE0F}\u{301}\u{FE0F}\u{302}\u{FE0F}\u{303}\u{FE0F}\u{304}")?.glyphs, [1, 2, 6, 4, 5])
        XCTAssertEqual(font.shape("a\u{301}\u{302}\u{303}")?.glyphs, [1, 2, 3, 4])
        XCTAssertEqual(font.shape("a\u{301}\u{302}\u{304}\u{303}")?.glyphs, [1, 2, 3, 5, 4])
        XCTAssertEqual(font.shape("a\u{301}\u{301}\u{302}\u{303}\u{304}")?.glyphs, [1, 2, 2, 3, 4, 5])
        XCTAssertEqual(font.shape("a\u{302}\u{303}\u{304}")?.glyphs, [1, 3, 4, 5])
    }

    func testPartsThatJoinMoveTheOnesBehindThem() throws {
        let font = try marked { $0.replace([["a"]] + marks.map { [$0] }, [(0, [(["a", "\u{301}"], "x")]), (1, [(["\u{302}", "\u{303}"], "y")]), (2, [(["\u{304}"], "z")]), (3, [(["\u{304}"], "x")])]) }
        XCTAssertEqual(font.shape("a\u{301}\u{302}\u{303}\u{304}")?.glyphs, [6, 7, 8])
    }

    func testTheNextRuleStartsBehindTheLastOne() throws {
        let font = try marked { $0.replace([["\u{301}"], ["\u{301}"]], [(0, [(["\u{301}"], "x")])]) }
        XCTAssertEqual(font.shape("a\u{301}\u{301}\u{301}\u{301}\u{301}")?.glyphs, [1, 6, 2, 6, 2, 2])
        let shared = try marked { $0.replace([["a", "\u{301}"]], [(0, [(["a"], "x"), (["\u{301}"], "z")])]) }
        XCTAssertEqual(shared.shape("a\u{301}")?.glyphs, [6, 8])
    }

    func testOnlyEmojiHaveNames() throws {
        var font = TestFont(family: "Segoe UI Emoji", postScript: "SegoeUIEmoji", advance: 1000)
        for scalar in "a←\u{1FC00}😀\u{E000}".unicodeScalars { font.add(scalar) }
        XCTAssertEqual(try XCTUnwrap(self.font(font.bytes())).glyphNames, ["", "", "", "u1FC00", "u1F600", ""])
        XCTAssertEqual(try marked { $0.replace([["a"]], after: [["\u{301}"]], [(0, [(["a"], "x")])]) }.glyphNames, [String](repeating: "", count: 9))
    }

    func testAnotherNameOfAGlyphStaysBehindAllGlyphs() throws {
        var font = TestFont(family: "Flags", postScript: "Flags", advance: 1000)
        for scalar in "🇦🇺🇳".unicodeScalars { font.add(scalar) }
        font.join("🇦🇺")
        font.join("🇺🇳", as: "🇦🇺")
        font.addPart("x")
        XCTAssertEqual(try XCTUnwrap(self.font(font.bytes())).glyphNames, ["", "u1F1E6", "u1F1FA", "u1F1F3", "u1F1E6_u1F1FA", "", "u1F1FA_u1F1F3"])
    }

    func testACharacterThatTheFontLacksHasNoShape() throws {
        let font = try marked { _ in }
        XCTAssertNil(font.shape("b"))
        XCTAssertNil(font.shape("a\u{305}"))
        XCTAssertEqual(font.shape("a\u{FE0F}")?.glyphs, [1])
        XCTAssertEqual(font.shape("\u{200D}")?.glyphs, [])
    }

    func testTheMissingGlyphIsNeverShownOrNamed() throws {
        let font = try marked {
            $0.add("😀")
            $0.replace([["😀"]], [(0, [(["😀"], "q")])])
        }
        XCTAssertNil(font.shape("😀"))
        XCTAssertEqual(font.shape("a")?.glyphs, [1])
        XCTAssertEqual(font.glyphNames, [String](repeating: "", count: 9) + ["u1F600"])
        let unmapped = try marked { $0.tables["cmap"] = TestFont.words([0, 1, 3, 10, 0, 12, 12, 0, 0, 28, 0, 0, 0, 1, 1, 0xF600, 1, 0xF601, 0, 0]) }
        XCTAssertNil(unmapped.shape("😀"))
        XCTAssertEqual(unmapped.glyphNames, ["", "u1F601"] + [String](repeating: "", count: 7))
    }

    func testOnlyKnownFormsOfARuleAreRead() throws {
        func width(_ table: [Int]) throws -> CGFloat? { try marked { $0.tables["GPOS"] = TestFont.layout("dist", [0], [[1, 0, 1, 8] + table]) }.shape("a")?.width }
        func glyphs(_ table: [Int]) throws -> [UInt16]? { try marked { $0.tables["GSUB"] = TestFont.layout("ccmp", [0], [[1, 0, 1, 8] + table]) }.shape("a")?.glyphs }
        XCTAssertEqual(try width([1, 8, 4, 100, 1, 1, 1]), 0.6)
        XCTAssertEqual(try width([1, 8, 4, 100, 3, 1, 1]), 0.5)
        XCTAssertEqual(try width([2, 10, 4, 1, 100, 1, 1, 1]), 0.6)
        XCTAssertEqual(try width([2, 10, 4, 0, 100, 1, 1, 1]), 0.5)
        XCTAssertEqual(try width([2, 10, 0x104, 1, 100, 1, 1, 1]), 0.5)
        XCTAssertEqual(try width([3, 10, 4, 1, 100, 1, 1, 1]), 0.5)
        XCTAssertEqual(try glyphs([2, 8, 1, 4, 1, 1, 1]), [4])
        XCTAssertEqual(try glyphs([3, 8, 1, 4, 1, 1, 1]), [1])
    }

    func testARuleThatUsesAHugeOneManyTimesIsCutShort() throws {
        let uses = 16_000, everything = [1, 0, 1, 8, 1, 6, 1, 2, 1, 0, 0xFFFF, 0]
        let rule = [6, 0, 1, 8, 3, 0, 1, 12 + uses * 4, 0, uses] + [Int](repeating: 0, count: uses * 2) + [1, 1, 1]
        let font = try marked { $0.tables["GSUB"] = TestFont.layout("ccmp", [1], [everything, rule]) }
        let glyph = try XCTUnwrap(font.shape("a")?.glyphs.first)
        XCTAssertGreaterThan(glyph, 1)
        XCTAssertLessThan(glyph, 20)
    }

    private func families(_ records: [(platform: Int, encoding: Int)], _ text: [UInt8]) throws -> [String] {
        var font = TestFont(family: "Names", postScript: "Names", advance: 500)
        font.tables["name"] = TestFont.words([0, records.count, 6 + records.count * 12] + records.flatMap { [$0.platform, $0.encoding, 0, 1, text.count, 0] }) + text
        let bytes = font.bytes()
        return try XCTUnwrap(OpenTypeFace.faces { Array(bytes[$0..<$0 + $1]) }.first).names.family
    }

    func testManyLongNamesAreCutShort() throws {
        let name = [UInt8](repeating: 0x61, count: 1_000)
        XCTAssertEqual(try families([(1, 0)], name).map(\.utf8.count), [1_000])
        XCTAssertEqual(try families([(platform: Int, encoding: Int)](repeating: (1, 0), count: 5_000), name).count, 16)
    }

    func testNamesInOtherEncodingsAreNotRead() throws {
        for (platform, encoding) in [(0, 3), (0, 4), (3, 0), (3, 1), (3, 10)] { XCTAssertEqual(try families([(platform, encoding)], [0, 0x4D, 0x04, 0x4F]), ["Mя"]) }
        XCTAssertEqual(try families([(1, 0)], [0x4D, 0x79]), ["My"])
        for (platform, encoding) in [(1, 1), (2, 0), (2, 1), (3, 2), (3, 5)] { XCTAssertEqual(try families([(platform, encoding)], [0x4D, 0x79]), []) }
    }

    func testAShortAnswerIsNoFont() {
        XCTAssertEqual(OpenTypeFace.faces { _, _ in [0, 1] }.count, 0)
        XCTAssertEqual(OpenTypeFace.faces { _, _ in [] }.count, 0)
    }

    func testDamagedRulesAreReadWithinTheirBounds() {
        let original = couples().bytes()
        for index in original.indices {
            var damaged = original
            damaged[index] = damaged[index] == 0xFF ? 0 : 0xFF
            for bytes in [damaged, Array(original.prefix(index))] {
                guard let font = font(bytes) else { continue }
                XCTAssertLessThanOrEqual(font.glyphNames.count, 1 << 16)
                for character in "a👩‍❤️‍👨👨‍❤‍👩" { XCTAssertGreaterThanOrEqual(font.shape(character)?.width ?? 0, 0) }
            }
        }
    }
}
