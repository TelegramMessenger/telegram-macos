#if !os(Windows)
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
        let fonts = try fonts(["system/fonts/emoji.ttf": emoji(), "system/fonts/truetype/text.ttf": text()])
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
                        for character in "a👩🏽‍🚀🇦🇨" { font.glyphs(in: character).forEach { XCTAssertGreaterThanOrEqual(font.advance(of: $0), 0) } }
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
        var files = ["system/fonts/plain.ttf": outlined("DejaVu Sans", "Book"), "system/fonts/heavy.ttf": outlined("DejaVu Sans", "Bold")]
        files["system/fonts/leaning.ttf"] = outlined("DejaVu Sans", "Oblique")
        files["system/fonts/mono.ttf"] = outlined("DejaVu Sans Mono", "Book")
        files["system/fonts/other.ttf"] = outlined("Zed", "Regular", "a漢")
        files["system/fonts/hollow.ttf"] = text("Liberation Sans")
        let fonts = try fonts(files)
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
    }
}

private struct TestFont {
    let family: String
    var style = "Regular"
    let postScript: String
    let advance: Int
    var format = 12
    var isExtended = false
    var hasOutlines = false
    private var glyphs: [Unicode.Scalar: Int] = [:]
    private var ligatures: [(parts: [Int], glyph: Int)] = []
    private var joined: [String: Int] = [:]
    private var count = 1

    init(family: String, style: String = "Regular", postScript: String, advance: Int, format: Int = 12) {
        (self.family, self.style, self.postScript, self.advance, self.format) = (family, style, postScript, advance, format)
    }

    mutating func add(_ scalar: Unicode.Scalar, as other: String? = nil) {
        glyphs[scalar] = other.flatMap { joined[$0] } ?? count
        if other == nil { count += 1 }
    }

    mutating func join(_ sequence: String, as other: String? = nil) {
        let glyph = other.flatMap { joined[$0] } ?? count
        ligatures.append((sequence.unicodeScalars.map { glyphs[$0] ?? 0 }, glyph))
        joined[sequence] = glyph
        if other == nil { count += 1 }
    }

    static func number(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    static func words(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 2) } }

    static func collectionHeader(count: Int, size: Int) -> [UInt8] {
        Array("ttcf".utf8) + number(0x10000, 4) + number(count, 4) + (0..<count).flatMap { number(20 + $0 * size, 4) }
    }

    static func moved(_ font: [UInt8], by distance: Int) -> [UInt8] {
        (0..<Int(font[5])).reduce(into: font) { font, record in
            let at = 12 + record * 16 + 8
            font.replaceSubrange(at..<at + 4, with: number(font[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } + distance, 4))
        }
    }

    func bytes() -> [UInt8] {
        var tables: [(String, [UInt8])] = [
            ("GSUB", substitutions()), ("cmap", characterMap()), ("head", [UInt8](repeating: 0, count: 18) + Self.number(1000, 2) + [UInt8](repeating: 0, count: 34)),
            ("hhea", [UInt8](repeating: 0, count: 34) + Self.number(1, 2)), ("hmtx", Self.words([advance] + [Int](repeating: 0, count: count))),
            ("maxp", Self.number(0x5000, 4) + Self.number(count, 2)), ("name", nameTable()),
        ]
        if hasOutlines { tables += [("glyf", []), ("loca", [])] }
        var header = Self.number(0x10000, 4) + Self.words([tables.count, 0, 0, 0]), body: [UInt8] = []
        for (tag, table) in tables {
            header += Array(tag.utf8) + Self.number(0, 4) + Self.number(12 + tables.count * 16 + body.count, 4) + Self.number(table.count, 4)
            body += table
        }
        return header + body
    }

    private func nameTable() -> [UInt8] {
        let texts = [(1, family), (2, style), (4, family + " " + style), (6, postScript)].map { ($0.0, Self.words($0.1.utf16.map(Int.init))) }
        var records: [UInt8] = [], storage: [UInt8] = []
        for (id, text) in texts {
            records += Self.words([3, 1, 0x409, id, text.count, storage.count])
            storage += text
        }
        return Self.words([0, texts.count, 6 + records.count]) + records + storage
    }

    private func characterMap() -> [UInt8] {
        let sorted = glyphs.map { (Int($0.key.value), $0.value) }.sorted { $0.0 < $1.0 }
        guard format == 4 else {
            let groups = sorted.flatMap { Self.number($0.0, 4) + Self.number($0.0, 4) + Self.number($0.1, 4) }
            return Self.words([0, 1, 3, 10]) + Self.number(12, 4) + Self.words([12, 0]) + Self.number(16 + groups.count, 4) + Self.number(0, 4) + Self.number(sorted.count, 4) + groups
        }
        let segments = sorted + [(0xFFFF, 0)], half = segments.count / 2
        let table = segments.map(\.0) + [0] + segments.map(\.0) + segments.enumerated().map { $0.offset < half ? 0 : ($0.element.1 - $0.element.0) & 0xFFFF }
            + segments.indices.map { $0 < half ? segments.count * 2 : 0 } + segments.map(\.1)
        return Self.words([0, 1, 3, 1]) + Self.number(12, 4) + Self.words([4, 14 + table.count * 2, 0, segments.count * 2, 0, 0, 0] + table)
    }

    private func substitutions() -> [UInt8] {
        let sets = Dictionary(grouping: ligatures) { $0.parts[0] }.sorted { $0.key < $1.key }
        var offsets: [Int] = [], records: [Int] = []
        for (_, ligatures) in sets {
            offsets.append(6 + sets.count * 2 + records.count * 2)
            var starts: [Int] = [], bodies: [Int] = []
            for ligature in ligatures {
                starts.append(2 + ligatures.count * 2 + bodies.count * 2)
                bodies += [ligature.glyph, ligature.parts.count] + ligature.parts.dropFirst()
            }
            records += [ligatures.count] + starts + bodies
        }
        let coverage = isExtended ? [2, sets.count] + sets.enumerated().flatMap { [$0.element.key, $0.element.key, $0.offset] } : [1, sets.count] + sets.map(\.key)
        let table = [1, 6 + sets.count * 2 + records.count * 2, sets.count] + offsets + records + coverage
        return Self.words([1, 0, 0, 10, 24, 1]) + Array("ccmp".utf8) + Self.words([8, 0, 1, 0, 1, 4, isExtended ? 7 : 4, 0, 1, 8] + (isExtended ? [1, 4, 0, 8] : []) + table)
    }
}
#endif
