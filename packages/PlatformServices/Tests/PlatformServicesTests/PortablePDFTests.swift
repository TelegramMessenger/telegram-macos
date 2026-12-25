import Foundation
import XCTest
@testable import PlatformServices

final class PortablePDFTests: XCTestCase {
    private let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("portable-pdf-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func file(_ font: PDFTestFont, _ name: String = "font.ttf") throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(font.bytes()).write(to: url)
        return url.path
    }

    private func make(_ text: NSAttributedString, _ fonts: PDFTestFonts, width: CGFloat = 612, height: CGFloat = 792,
                      pages: Int = 100, bytes: Int = 1 << 24) -> [UInt8]? {
        let layout = PlatformPDFLayout(page: CGSize(width: width, height: height), margin: 36, maximumPages: pages, maximumBytes: bytes)
        return PortablePDF.document(of: text, layout: layout, fonts: fonts, files: PlatformRegularFiles(), stores: true).map { [UInt8]($0) }
    }

    private func make(_ text: String, _ characters: String) throws -> [UInt8] {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: characters)))
        return try XCTUnwrap(make(NSAttributedString(string: text), fonts))
    }

    private func streams(_ pdf: [UInt8]) -> [[UInt8]] {
        var streams: [[UInt8]] = [], at = 0
        while let start = find("stream\n", in: pdf, from: at), let end = find("\nendstream", in: pdf, from: start) {
            streams.append(inflated(Array(pdf[start + 7 ..< end])))
            at = end + 10
        }
        return streams
    }

    private func inflated(_ data: [UInt8]) -> [UInt8] {
        var at = 2, output: [UInt8] = []
        while at + 5 <= data.count {
            let isLast = data[at] & 1 == 1, count = Int(data[at + 1]) | Int(data[at + 2]) << 8
            guard at + 5 + count <= data.count else { break }
            output += data[at + 5 ..< at + 5 + count]
            at += 5 + count
            if isLast { break }
        }
        return output
    }

    private func find(_ needle: String, in bytes: [UInt8], from start: Int) -> Int? {
        let needle = Array(needle.utf8)
        guard bytes.count >= needle.count, start <= bytes.count - needle.count else { return nil }
        return (start ... bytes.count - needle.count).first { bytes[$0 ..< $0 + needle.count].elementsEqual(needle) }
    }

    private func text(_ pdf: [UInt8]) -> String { String(decoding: streams(pdf).flatMap { $0 }, as: UTF8.self) }

    private func count(_ needle: String, in pdf: [UInt8]) -> Int {
        String(decoding: pdf, as: UTF8.self).components(separatedBy: needle).count - 1
    }

    func testTextIsWrittenWithTheLettersToCopy() throws {
        let pdf = try make("Ab я", "Abя ")
        let content = text(pdf)
        XCTAssertTrue(content.contains("Tm <0001000200030004> Tj"))
        for entry in ["<0001> <0041>", "<0002> <0062>", "<0003> <0020>", "<0004> <044F>"] { XCTAssertTrue(content.contains(entry), entry) }
        XCTAssertEqual(Array(pdf.prefix(8)), Array("%PDF-1.7".utf8))
        XCTAssertEqual(Array(pdf.suffix(6)), Array("%%EOF\n".utf8))
    }

    func testTheSameTextGivesTheSameBytes() throws {
        XCTAssertEqual(try make("aab\nb a", "ab "), try make("aab\nb a", "ab "))
    }

    func testEveryCrossReferenceNamesItsObject() throws {
        let pdf = try make("ab", "ab")
        let whole = String(decoding: pdf.map { $0 < 128 ? $0 : 46 }, as: UTF8.self)
        let table = try XCTUnwrap(Int(whole.components(separatedBy: "startxref\n").last?.split(separator: "\n").first ?? ""))
        let lines = String(decoding: pdf[table...], as: UTF8.self).split(separator: "\n")
        let total = try XCTUnwrap(Int(lines[1].split(separator: " ").last ?? ""))
        XCTAssertGreaterThan(total, 5)
        for number in 1 ..< total {
            let place = try XCTUnwrap(Int(lines[2 + number].prefix(10)))
            let expected = Array("\(number) 0 obj".utf8)
            XCTAssertEqual(Array(pdf[place ..< place + expected.count]), expected)
        }
    }

    func testPagesBreakAndTheLimitsGiveNothing() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "word ")))
        let long = NSAttributedString(string: String(repeating: "word ", count: 600))
        let pdf = try XCTUnwrap(make(long, fonts, width: 200, height: 300))
        let pages = count("/Type /Page /", in: pdf)
        XCTAssertGreaterThan(pages, 3)
        XCTAssertNotNil(make(long, fonts, width: 200, height: 300, pages: pages))
        XCTAssertNil(make(long, fonts, width: 200, height: 300, pages: pages - 1))
        XCTAssertNil(make(long, fonts, bytes: 500))
        XCTAssertNil(make(long, fonts, height: 80))
        XCTAssertNotNil(make(long, fonts, bytes: Int.max))
    }

    func testAWordWiderThanTheLineIsBrokenBetweenLetters() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "a")))
        let pdf = try XCTUnwrap(make(NSAttributedString(string: String(repeating: "a", count: 100)), fonts, width: 172))
        XCTAssertEqual(text(pdf).components(separatedBy: " Tj ET").count - 1, 7)
    }

    func testAnEmptyTextIsOneBlankPage() throws {
        let pdf = try XCTUnwrap(make(NSAttributedString(string: ""), PDFTestFonts()))
        XCTAssertEqual(count("/Type /Page /", in: pdf), 1)
    }

    func testTextThatNeedsShapingGivesNoPDF() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "a")))
        for value in ["a שלום", "مرحبا", "नमस्ते", "สวัสดี", "ab\u{202E}cd", "\u{10900}"] {
            XCTAssertNil(make(NSAttributedString(string: value), fonts), value)
        }
        XCTAssertNotNil(make(NSAttributedString(string: "a\u{200B}"), fonts))
    }

    func testAMissingLetterComesFromAnotherFont() throws {
        var fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "a")))
        fonts.others["я"] = try file(PDFTestFont(characters: "я"), "other.ttf")
        let content = text(try XCTUnwrap(make(NSAttributedString(string: "aя"), fonts)))
        XCTAssertTrue(content.contains("/F1 12 Tf"))
        XCTAssertTrue(content.contains("/F2 12 Tf"))
        XCTAssertTrue(content.contains("<0001> <044F>"))
    }

    func testALetterThatNormalisesToAnotherIsCopiedAsWritten() throws {
        let content = text(try make("\u{212B}e\u{301}", "\u{C5}\u{E9}"))
        XCTAssertTrue(content.contains("<0001> <212B>"))
        XCTAssertTrue(content.contains("<0002> <00650301>"))
    }

    func testALetterNoFontHasIsABoxThatCanBeCopied() throws {
        let content = text(try make("a漢", "a"))
        XCTAssertTrue(content.contains("<00010002> Tj"))
        XCTAssertTrue(content.contains("<0002> <6F22>"))
    }

    func testAFontThatForbidsEmbeddingIsLeftAlone() throws {
        for type in [2, 0x100, 0x200] {
            let closed = try file(PDFTestFont(characters: "a", embedding: type), "closed-\(type).ttf")
            XCTAssertNil(make(NSAttributedString(string: "a"), PDFTestFonts(regular: closed)), "\(type)")
        }
        for type in [0, 4, 8] {
            let open = try file(PDFTestFont(characters: "a", embedding: type), "open-\(type).ttf")
            XCTAssertNotNil(make(NSAttributedString(string: "a"), PDFTestFonts(regular: open)), "\(type)")
        }
    }

    func testAFontReachedThroughALinkIsRead() throws {
        let link = folder.appendingPathComponent("link.ttf").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: try file(PDFTestFont(characters: "a")))
        XCTAssertNotNil(make(NSAttributedString(string: "a"), PDFTestFonts(regular: link)))
    }

    func testOnlyTheUsedOutlinesAndTheirPartsAreEmbedded() throws {
        var font = PDFTestFont(characters: "abcd")
        font.composite = [1, 2]
        let fonts = PDFTestFonts(regular: try file(font))
        let pdf = try XCTUnwrap(make(NSAttributedString(string: "d"), fonts))
        let program = try XCTUnwrap(streams(pdf).first { $0.starts(with: [0, 1, 0, 0]) })
        func number(_ at: Int, _ size: Int) -> Int { program[at ..< at + size].reduce(0) { $0 << 8 | Int($1) } }
        let record = try XCTUnwrap((0 ..< number(4, 2)).map { 12 + $0 * 16 }.first { program[$0 ..< $0 + 4].elementsEqual(Array("loca".utf8)) })
        let places = (0 ... 5).map { number(number(record + 8, 4) + $0 * 4, 4) }
        XCTAssertEqual(zip(places, places.dropFirst()).map { $0 < $1 }, [true, true, true, false, true])
    }

    func testStylesAreDrawn() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "ab")), bold: try file(PDFTestFont(characters: "ab", advance: 700), "bold.ttf"))
        func key(_ name: String) -> NSAttributedString.Key { NSAttributedString.Key(name) }
        let text = NSMutableAttributedString(string: "ab\nab", attributes: [key("NSColor"): PlatformColor(red: 1, green: 0, blue: 0)])
        text.addAttributes([key("NSUnderline"): 1, key("NSBackgroundColor"): PlatformColor(red: 0, green: 1, blue: 0), key("NSKern"): 2.0,
                            key("NSFont"): PlatformPDFFont(size: 20, isBold: true), key("Alignment"): PlatformPDFAlignment.trailing],
                           range: NSRange(location: 3, length: 2))
        let content = self.text(try XCTUnwrap(make(text, fonts)))
        XCTAssertTrue(content.contains("/F1 12 Tf 1 0 0 rg 0 Tc 1 0 0 1 36 "))
        XCTAssertTrue(content.contains("/F2 20 Tf 1 0 0 rg 2 Tc 1 0 0 1 544 "))
        XCTAssertTrue(content.contains("0 1 0 rg 544 "))
        XCTAssertEqual(content.components(separatedBy: " re f").count - 1, 2)
    }

    func testAnItalicTheSystemLacksIsSlanted() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "ab")))
        let text = NSMutableAttributedString(string: "a\nb")
        text.addAttribute(NSAttributedString.Key("NSFont"), value: PlatformPDFFont(size: 12, isItalic: true), range: NSRange(location: 2, length: 1))
        let content = self.text(try XCTUnwrap(make(text, fonts)))
        XCTAssertTrue(content.contains("1 0 0 1 36 "))
        XCTAssertTrue(content.contains("1 0 0.2 1 36 "))
    }

    private func rounds(_ name: String, _ usual: Int) -> Int { ProcessInfo.processInfo.environment[name].flatMap { Int($0) } ?? usual }

    private func table(_ tag: String, in font: [UInt8]) -> (offset: Int, length: Int, entry: Int) {
        let entry = (0 ..< Int(font[5])).map { 12 + $0 * 16 }.first { String(decoding: font[$0 ..< $0 + 4], as: UTF8.self) == tag }!
        let number = { (at: Int) in font[at ..< at + 4].reduce(0) { $0 << 8 | Int($1) } }
        return (number(entry + 8), number(entry + 12), entry)
    }

    private func survives(_ bytes: [UInt8], _ text: String = "abяab") throws {
        let url = folder.appendingPathComponent("damaged.ttf")
        try Data(bytes).write(to: url)
        _ = make(NSAttributedString(string: text), PDFTestFonts(regular: url.path), pages: 10, bytes: 1 << 20)
    }

    private func whole() -> [UInt8] {
        var font = PDFTestFont(characters: "abя")
        font.composite = [1, 2]
        return font.bytes()
    }

    func testDamagedFontsNeverCrash() throws {
        let whole = whole()
        var random = SystemSeed(state: 7)
        for _ in 0 ..< rounds("PDF_DAMAGE_ROUNDS", 250) {
            var bytes = whole
            if Int(random.next() % 8) == 0 { bytes.removeLast(Int(random.next() % UInt64(bytes.count))) }
            for _ in 0 ..< 1 + random.next() % 6 where !bytes.isEmpty {
                let at = Int(random.next() % UInt64(bytes.count))
                bytes[at] = random.next() % 2 == 0 ? UInt8(truncatingIfNeeded: random.next()) : 0xFF
            }
            try survives(bytes)
        }
    }

    func testAGlyphCountOfSixtyFiveThousandNeverCrashes() throws {
        var bytes = whole()
        let maxp = table("maxp", in: bytes).offset
        bytes.replaceSubrange(maxp + 4 ..< maxp + 6, with: [0xFF, 0xFF])
        try survives(bytes)
    }

    func testATableOfFourGigabytesNeverCrashes() throws {
        for tag in ["glyf", "loca", "cmap", "hmtx", "name"] {
            var bytes = whole()
            let entry = table(tag, in: bytes).entry
            bytes.replaceSubrange(entry + 12 ..< entry + 16, with: [0xFF, 0xFF, 0xFF, 0xFF])
            try survives(bytes)
        }
    }

    func testATableBeyondTheEndOfTheFileNeverCrashes() throws {
        for tag in ["glyf", "loca", "head", "hhea"] {
            var bytes = whole()
            let entry = table(tag, in: bytes).entry
            bytes.replaceSubrange(entry + 8 ..< entry + 12, with: [0xFF, 0xFF, 0xFF, 0x00])
            try survives(bytes)
        }
    }

    func testAGlyphThatContainsItselfNeverCrashes() throws {
        var bytes = whole()
        let glyf = table("glyf", in: bytes).offset, own = 3
        bytes.replaceSubrange(glyf + own * 34 + 12 ..< glyf + own * 34 + 14, with: [0, UInt8(own)])
        try survives(bytes)
    }

    func testFontsCutAtEveryTableNeverCrash() throws {
        let bytes = whole()
        for tag in ["OS/2", "cmap", "glyf", "head", "hhea", "hmtx", "loca", "maxp", "name"] {
            try survives(Array(bytes.prefix(table(tag, in: bytes).offset + 1)))
            try survives(Array(bytes.prefix(table(tag, in: bytes).offset)))
        }
    }

    func testAnEmptyTableNeverCrashes() throws {
        for tag in ["OS/2", "cmap", "glyf", "head", "hhea", "hmtx", "loca", "maxp", "name"] {
            var bytes = whole()
            let entry = table(tag, in: bytes).entry
            bytes.replaceSubrange(entry + 12 ..< entry + 16, with: [0, 0, 0, 0])
            try survives(bytes)
        }
    }

    func testMixedTextNeverCrashes() throws {
        let fonts = PDFTestFonts(regular: try file(PDFTestFont(characters: "ab я-.")))
        let pieces = ["a", "b", " ", "я", "-", ".", "\n", "\r\n", "\t", "漢", "\u{301}", "\u{200D}", "\u{FEFF}", "\u{0}", "\u{FFFC}", "👨‍👩‍👧", "e\u{301}", "\u{A0}", "한"]
        var random = SystemSeed(state: 11)
        for _ in 0 ..< rounds("PDF_MIXED_ROUNDS", 60) {
            let value = (0 ..< Int(random.next() % 200)).map { _ in pieces[Int(random.next() % UInt64(pieces.count))] }.joined()
            let width = CGFloat(73 + random.next() % 500), height = CGFloat(90 + random.next() % 700)
            _ = make(NSAttributedString(string: value), fonts, width: width, height: height, pages: 1000)
        }
    }
}

private struct SystemSeed {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
}

private struct PDFTestFonts: PlatformFonts {
    var regular: String?
    var bold: String?
    var others: [Unicode.Scalar: String] = [:]

    func typeface(named name: String?, size: CGFloat) -> PlatformTypeface { Platform.headless().fonts.typeface(named: name, size: size) }

    func fontFile(for font: PlatformPDFFont) -> PlatformFontFile? {
        (font.isBold ? bold ?? regular : regular).map { PlatformFontFile(path: $0, face: 0) }
    }

    func fontFile(containing scalar: Unicode.Scalar, for font: PlatformPDFFont) -> PlatformFontFile? {
        others[scalar].map { PlatformFontFile(path: $0, face: 0) }
    }
}

private struct PDFTestFont {
    let characters: String
    var advance = 500
    var embedding = 0
    var composite: [Int]?

    private func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    private func words(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 2) } }

    func bytes() -> [UInt8] {
        let scalars = Array(characters.unicodeScalars)
        let count = scalars.count + 1
        let square = words([1, 0, 0, 400, 700, 3, 0]) + [1, 1, 1, 1] + words([0, 400, 0, -400, 0, 0, 700, 0])
        var glyphs: [UInt8] = [], places = [0]
        for glyph in 0 ..< count {
            if glyph == count - 1, let parts = composite {
                glyphs += words([-1, 0, 0, 400, 700])
                for (index, part) in parts.enumerated() { glyphs += words([index + 1 < parts.count ? 0x23 : 0x3, part, 0, 0]) }
            } else {
                glyphs += square
            }
            places.append(glyphs.count)
        }
        var head = [UInt8](repeating: 0, count: 54)
        head.replaceSubrange(18 ..< 20, with: words([1000]))
        head.replaceSubrange(36 ..< 44, with: words([0, -200, 500, 800]))
        let hhea = number(0x10000, 4) + words([800, -200, 0]) + [UInt8](repeating: 0, count: 24) + words([count])
        var metrics = [UInt8](repeating: 0, count: 96)
        metrics.replaceSubrange(0 ..< 2, with: words([4]))
        metrics.replaceSubrange(8 ..< 10, with: words([embedding]))
        var sorted = scalars.enumerated().map { (Int($0.element.value), $0.offset + 1) }
        sorted.sort { $0.0 < $1.0 }
        let groups = sorted.flatMap { number($0.0, 4) + number($0.0, 4) + number($0.1, 4) }
        let map = words([0, 1, 3, 10]) + number(12, 4) + words([12, 0]) + number(16 + groups.count, 4) + number(0, 4) + number(sorted.count, 4) + groups
        let family = words("Test".utf16.map { Int($0) })
        let names = words([0, 2, 30]) + words([3, 1, 0x409, 1, family.count, 0]) + words([3, 1, 0x409, 6, family.count, 0]) + family
        let tables: [(String, [UInt8])] = [
            ("OS/2", metrics), ("cmap", map), ("glyf", glyphs), ("head", head), ("hhea", hhea),
            ("hmtx", (0 ..< count).flatMap { _ in words([advance, 0]) }), ("loca", words(places.map { $0 / 2 })),
            ("maxp", number(0x5000, 4) + words([count])), ("name", names),
        ]
        var header = number(0x10000, 4) + words([tables.count, 0, 0, 0]), body: [UInt8] = []
        for (tag, table) in tables {
            header += Array(tag.utf8) + number(0, 4) + number(12 + tables.count * 16 + body.count, 4) + number(table.count, 4)
            body += table
        }
        return header + body
    }
}
