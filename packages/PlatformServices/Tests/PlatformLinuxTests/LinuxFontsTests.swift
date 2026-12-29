#if !os(Windows)
import FontFixtures
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxFontsTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("linux-fonts-\(UUID().uuidString)").path

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: root) }

    private func fonts(_ files: [String: [UInt8]], dataDirectories: String? = nil) throws -> LinuxFonts {
        for (name, bytes) in files {
            let file = URL(fileURLWithPath: root + "/" + name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes).write(to: file)
        }
        return LinuxFonts(environment: ["XDG_DATA_HOME": root + "/own", "XDG_DATA_DIRS": dataDirectories ?? root + "/system"], home: root + "/home")
    }

    private func emoji(_ change: (inout TestFont) -> Void = { _ in }) -> [UInt8] {
        var font = TestFont(family: "Noto Color Emoji", postScript: "NotoColorEmoji", advance: 1250)
        for scalar in "😀👍🏽👩\u{200D}🚀🇦🇨🇺🇳❤🔥1\u{20E3}".unicodeScalars { font.add(scalar) }
        for sequence in ["👍🏽", "👩\u{200D}🚀", "👩🏽\u{200D}🚀", "🇦🇺", "🇦🇨", "❤\u{200D}🔥", "1\u{20E3}"] { font.join(sequence) }
        change(&font)
        return font.bytes()
    }

    private func text(_ family: String = "DejaVu Sans", style: String = "Book", advance: Int = 500, format: Int = 4, _ characters: String = "ab1 ❤") -> [UInt8] {
        var font = TestFont(family: family, style: style, postScript: family.filter { $0 != " " } + "-" + style, advance: advance, format: format)
        for scalar in characters.unicodeScalars { font.add(scalar) }
        return font.bytes()
    }

    private func names(_ typeface: PlatformTypeface, _ text: String) -> [String?] {
        typeface.runs(in: text).flatMap { $0.glyphs.map(typeface.glyphName) }
    }

    func testAnEmojiIsOneGlyphOnlyWhenTheFontHasIt() throws {
        let typeface = try fonts(["system/fonts/emoji.ttf": emoji()]).typeface(named: "AppleColorEmoji", size: 20)
        XCTAssertEqual(names(typeface, "😀"), ["u1F600"])
        XCTAssertEqual(names(typeface, "👍🏽"), ["u1F44D.3"])
        XCTAssertEqual(names(typeface, "👩‍🚀"), ["u1F469_u1F680"])
        XCTAssertEqual(names(typeface, "👩🏽‍🚀"), ["u1F469_u1F680.3"])
        XCTAssertEqual(names(typeface, "🇦🇨"), ["u1F1E6_u1F1E8"])
        XCTAssertEqual(names(typeface, "1️⃣"), ["u0031_u20E3"])
        XCTAssertEqual(names(typeface, "❤️‍🔥"), ["u2764_u1F525"])
        XCTAssertEqual(names(typeface, "😀🏽"), ["u1F600", "u1F3FD"])
        XCTAssertEqual(names(typeface, "🇨🇦"), ["u1F1E8", "u1F1E6"])
        XCTAssertEqual(typeface.runs(in: "👩‍🚀😀").map(\.font), ["AppleColorEmoji"])
        XCTAssertTrue(typeface.renders("👩‍🚀"))
        XCTAssertFalse(typeface.renders("🍕"))
        XCTAssertEqual(typeface.glyphCount(in: "🍕🏽"), 2)
        XCTAssertEqual(typeface.glyphCount(in: "\u{FE0F}"), 0)
    }

    func testEveryNameOfASharedGlyphIsListedInItsReadingOrder() throws {
        let typeface = try fonts(["system/fonts/emoji.ttf": emoji { font in
            font.join("🇺🇳", as: "🇦🇺")
            font.add("\u{FE4E5}", as: "🇦🇺")
            font.join("🚀\u{200D}👩", as: "👩\u{200D}🚀")
            font.join("🔥\u{200D}❤", as: "❤\u{200D}🔥")
            font.join("👩\u{200D}👩")
        }]).typeface(named: "AppleColorEmoji", size: 20)
        let listed = (0..<typeface.glyphCount).compactMap { typeface.glyphName(UInt16($0)) }
        XCTAssertEqual(Set(listed).count, listed.count)
        XCTAssertTrue(Set(listed).isSuperset(of: ["u1F600", "u1F1E6_u1F1FA", "u1F1FA_u1F1F3", "u1F469_u1F680", "u2764_u1F525"]))
        XCTAssertFalse(listed.contains { $0.contains("FE4E5") || $0.contains("200D") || ["u1F680_u1F469", "u1F525_u2764", "u1F469_u1F469"].contains($0) })
        XCTAssertNil(typeface.glyphName(0))
        XCTAssertNil(typeface.glyphName(.max))
    }

    func testTextUsesItsOwnFontAndBorrowsEmoji() throws {
        let fonts: any PlatformFonts = try fonts(["system/fonts/emoji.ttf": emoji(), "system/fonts/truetype/text.ttf": text()])
        for name in [nil, "Helvetica", "DejaVu Sans", "DejaVuSans-Book"] {
            let typeface = fonts.typeface(named: name, size: 10)
            XCTAssertEqual(typeface.runs(in: "ab😀❤❤️1️⃣1漢").map(\.font), ["DejaVu Sans", "AppleColorEmoji", "DejaVu Sans", "AppleColorEmoji", "DejaVu Sans", "LastResort"].map { name == "DejaVuSans-Book" && $0 == "DejaVu Sans" ? "DejaVuSans-Book" : $0 })
            XCTAssertEqual(typeface.width(of: "ab"), 10)
            XCTAssertEqual(typeface.width(of: "a👩🏽‍🚀"), 17.5)
            XCTAssertTrue(typeface.renders("a 👍🏽"))
            XCTAssertFalse(typeface.renders("漢"))
        }
    }

    func testBothCharacterMapsAnExtendedLookupAndACollectionAreRead() throws {
        let extended = emoji { $0.isExtended = true }
        let collection = [text("Noto Sans", format: 12), extended].enumerated().reduce(into: TestFont.collectionHeader(count: 2, size: extended.count * 2)) { file, font in
            file += TestFont.moved(font.element, by: 20 + font.offset * extended.count * 2) + [UInt8](repeating: 0, count: extended.count * 2 - font.element.count)
        }
        let fonts = try fonts(["own/fonts/all.ttc": collection])
        XCTAssertEqual(fonts.typeface(named: nil, size: 10).runs(in: "ab").map(\.font), ["Noto Sans"])
        XCTAssertEqual(names(fonts.typeface(named: "AppleColorEmoji", size: 10), "👩🏽‍🚀"), ["u1F469_u1F680.3"])
    }

    func testTheRegularStyleAndTheFirstFolderWin() throws {
        let fonts = try fonts(["own/fonts/z.ttf": text(advance: 300), "home/.fonts/y.otf": text("Mira", advance: 700), "system/fonts/a.ttf": text(style: "Bold", advance: 900),
                               "system/fonts/b.ttf": text(advance: 500), "system/fonts/c.txt": text("Notes"), "system/fonts/d.ttf": text("Mira", style: "Bold Oblique", advance: 100)])
        XCTAssertEqual(fonts.typeface(named: nil, size: 10).width(of: "a"), 3)
        XCTAssertEqual(fonts.typeface(named: "Mira", size: 10).width(of: "a"), 7)
        XCTAssertEqual(fonts.typeface(named: "DejaVuSans-Bold", size: 10).width(of: "a"), 9)
        XCTAssertEqual(fonts.typeface(named: "Notes", size: 10).width(of: "a"), 3)
    }

    func testWithoutFontsTheHeadlessAnswerStays() throws {
        let headless = Platform.headless()
        let fonts = try fonts(["system/fonts/text.ttf": text()], dataDirectories: "relative")
        for name in [nil, "Helvetica", "AppleColorEmoji"] {
            XCTAssertEqual(fonts.typeface(named: name, size: 10).width(of: "a👩🏽‍🚀"), headless.fonts.typeface(named: name, size: 10).width(of: "a👩🏽‍🚀"))
        }
        let installed = Platform.headless(fonts: try self.fonts([:])).fonts
        XCTAssertEqual(installed.typeface(named: "AppleColorEmoji", size: 10).glyphCount, 0)
        XCTAssertEqual(installed.typeface(named: "Helvetica", size: 10).width(of: "a"), 5)
    }

    func testCutAndDamagedFilesAreRefusedOrReadWithinTheirBounds() throws {
        for original in [emoji(), text(), emoji { $0.isExtended = true }] {
            for index in original.indices {
                var damaged = original
                damaged[index] = damaged[index] == 0xFF ? 0 : 0xFF
                for bytes in [damaged, Array(original.prefix(index))] {
                    for face in OpenTypeFace.faces({ $0 >= 0 && $1 > 0 && $0 + $1 <= bytes.count ? Array(bytes[$0..<$0 + $1]) : nil }) {
                        _ = face.names
                        guard let font = OpenTypeFont(face) else { continue }
                        XCTAssertLessThanOrEqual(font.glyphNames.count, 1 << 16)
                        for character in "a👩🏽‍🚀🇦🇨" { XCTAssertGreaterThanOrEqual(font.shape(character)?.width ?? 0, 0) }
                    }
                }
            }
        }
        let fonts = try fonts(["system/fonts/a.ttf": Array(text().prefix(200)), "system/fonts/b.ttf": [], "system/fonts/c.ttf": text("Liberation Sans")])
        XCTAssertEqual(fonts.typeface(named: nil, size: 10).runs(in: "a").map(\.font), ["Liberation Sans"])
    }
}

extension LinuxFontsTests {
    private func outlined(_ family: String, _ style: String, _ characters: String = "a") -> [UInt8] {
        var font = TestFont(family: family, style: style, postScript: family.filter { $0 != " " } + "-" + style.filter { $0 != " " }, advance: 500)
        font.hasOutlines = true
        for scalar in characters.unicodeScalars { font.add(scalar) }
        return font.bytes()
    }

    func testAPageGetsTheFileOfTheFamilyAndStyle() throws {
        let files = ["system/fonts/plain.ttf": outlined("DejaVu Sans", "Book"), "system/fonts/heavy.ttf": outlined("DejaVu Sans", "Bold"),
                     "system/fonts/leaning.ttf": outlined("DejaVu Sans", "Oblique"), "system/fonts/mono.ttf": outlined("DejaVu Sans Mono", "Book"),
                     "system/fonts/other.ttf": outlined("Zed", "Regular", "a漢"), "system/fonts/hollow.ttf": text("Liberation Sans")]
        let fonts: any PlatformFonts = try fonts(files)
        func name(_ font: PlatformPDFFont) -> String? { fonts.fontFile(for: font).map { ($0.path as NSString).lastPathComponent } }
        XCTAssertEqual(name(PlatformPDFFont(size: 12)), "plain.ttf")
        XCTAssertEqual(name(PlatformPDFFont(name: "Helvetica", size: 12, isBold: true)), "heavy.ttf")
        XCTAssertEqual(name(PlatformPDFFont(size: 12, isItalic: true)), "leaning.ttf")
        XCTAssertEqual(name(PlatformPDFFont(size: 12, isMonospaced: true)), "mono.ttf")
        XCTAssertEqual(name(PlatformPDFFont(name: "Zed", size: 12)), "other.ttf")
        XCTAssertEqual(name(PlatformPDFFont(name: "Liberation Sans", size: 12)), "plain.ttf")
        XCTAssertEqual(fonts.fontFile(containing: "漢", for: PlatformPDFFont(size: 12)).map { ($0.path as NSString).lastPathComponent }, "other.ttf")
        XCTAssertNil(fonts.fontFile(containing: "б", for: PlatformPDFFont(size: 12)))
        XCTAssertNil(fonts.fontFile(containing: "б", for: PlatformPDFFont(size: 12)))
        XCTAssertNotNil(fonts.fontFile(containing: "漢", for: PlatformPDFFont(size: 12)))
        let slashed = try self.fonts(["é/fonts/a.ttf": outlined("Zed", "Regular")], dataDirectories: root + String(repeating: "/", count: 14) + "é")
        XCTAssertEqual(slashed.fontFile(for: PlatformPDFFont(name: "Zed", size: 12)).map { $0.path.pathWithSingleSlashes.lastPathComponent }, "a.ttf")
    }
}
#endif
