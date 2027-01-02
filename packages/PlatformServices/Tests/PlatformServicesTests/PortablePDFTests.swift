import FontFixtures
import Foundation
import TelegramRust
import XCTest
@testable import PlatformServices

final class PortablePDFTests: FolderTestCase {
    private func fonts(_ fonts: PDFTestFont...) throws -> InstalledFonts {
        try folder(Dictionary(uniqueKeysWithValues: fonts.enumerated().map { ("\($0.offset).ttf", $0.element.bytes()) }))
    }

    private func folder(_ files: [String: [UInt8]]) throws -> InstalledFonts {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, bytes) in files { try Data(bytes).write(to: folder.appendingPathComponent(name)) }
        return InstalledFonts(directories: [folder.path], emoji: [], text: ["Test"], printed: ["Test"], monospaced: ["Test"])
    }

    private func make(_ text: NSAttributedString, _ fonts: InstalledFonts, width: CGFloat = 612, height: CGFloat = 792,
                      pages: Int = 100, bytes: Int = 1 << 24) -> [UInt8]? {
        let layout = PlatformPDFLayout(page: CGSize(width: width, height: height), margin: 36, maximumPages: pages, maximumBytes: bytes)
        return PortablePDF.document(of: text, layout: layout, fonts: fonts).map { [UInt8]($0) }
    }

    private func make(_ text: String, _ characters: String) throws -> [UInt8] {
        try XCTUnwrap(make(NSAttributedString(string: text), fonts(PDFTestFont(characters: characters))))
    }

    private func text(_ pdf: [UInt8]) throws -> String {
        var text = "", at = 0
        while let start = find("stream\n", in: pdf, from: at), let end = find("\nendstream", in: pdf, from: start) {
            let stream = Array(pdf[start + 7 ..< end])
            text += String(decoding: try XCTUnwrap(telegram_inflate(2 | 1 << 28, stream, stream.count).bytes), as: UTF8.self)
            at = end + 10
        }
        return text
    }

    private func find(_ needle: String, in bytes: [UInt8], from start: Int) -> Int? {
        let needle = Array(needle.utf8)
        guard bytes.count >= needle.count, start <= bytes.count - needle.count else { return nil }
        return (start ... bytes.count - needle.count).first { bytes[$0 ..< $0 + needle.count].elementsEqual(needle) }
    }

    private func count(_ needle: String, in pdf: [UInt8]) -> Int {
        String(decoding: pdf, as: UTF8.self).components(separatedBy: needle).count - 1
    }

    func testTextIsWrittenWithTheLettersToCopy() throws {
        let pdf = try make("Ab я", "Abя ")
        let content = try text(pdf)
        XCTAssertTrue(content.contains("Tm <0001000200030004> Tj"))
        for entry in ["<0001> <0041>", "<0002> <0062>", "<0003> <0020>", "<0004> <044F>"] { XCTAssertTrue(content.contains(entry), entry) }
        XCTAssertEqual(Array(pdf.prefix(8)), Array("%PDF-1.7".utf8))
        XCTAssertEqual(Array(pdf.suffix(6)), Array("%%EOF\n".utf8))
    }

    func testPagesBreakAndTheLimitsGiveNothing() throws {
        let fonts = try fonts(PDFTestFont(characters: "word "))
        let long = NSAttributedString(string: String(repeating: "word ", count: 600))
        let pdf = try XCTUnwrap(make(long, fonts, width: 200, height: 300))
        let pages = count("/Type /Page /", in: pdf)
        XCTAssertGreaterThan(pages, 3)
        XCTAssertNotNil(make(long, fonts, width: 200, height: 300, pages: pages))
        XCTAssertNil(make(long, fonts, width: 200, height: 300, pages: pages - 1))
        XCTAssertNil(make(long, fonts, bytes: 500))
        XCTAssertNil(make(long, fonts, height: 80))
        XCTAssertNotNil(make(long, fonts, bytes: Int.max))
        XCTAssertEqual(count("/Type /Page /", in: try XCTUnwrap(make(NSAttributedString(string: ""), fonts))), 1)
    }

    func testTheChosenFaceOfACollectionIsWritten() throws {
        let faces = [PDFTestFont(family: "Next", characters: "a"), PDFTestFont(characters: "b")].map { $0.bytes() }, size = faces[0].count
        let collection = TestFont.collectionHeader(count: 2, size: size) + TestFont.moved(faces[0], by: 20) + TestFont.moved(faces[1], by: 20 + size)
        XCTAssertEqual(try make(NSAttributedString(string: "b"), folder(["faces.ttc": collection])), try make("b", "b"))
    }

    func testAFontReachedThroughALinkIsRead() throws {
        let fonts = try fonts(), font = try writeFile("font.data", PDFTestFont(characters: "a").bytes()).path
        let folder = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.pathExtension.isEmpty })
        guard (try? FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("link.ttf").path, withDestinationPath: font)) != nil else { throw XCTSkip("Creating symbolic links is unavailable on this host") }
        XCTAssertNotNil(make(NSAttributedString(string: "a"), fonts))
    }

    func testStylesAreDrawn() throws {
        let fonts = try fonts(PDFTestFont(characters: "ab"), PDFTestFont(style: "Bold", characters: "ab", advance: 700))
        func key(_ name: String) -> NSAttributedString.Key { NSAttributedString.Key(name) }
        let text = NSMutableAttributedString(string: "ab\nab", attributes: [key("NSColor"): PlatformColor(red: 1, green: 0, blue: 0)])
        text.addAttributes([key("NSUnderline"): 1, key("NSBackgroundColor"): PlatformColor(red: 0, green: 1, blue: 0), key("NSKern"): 2.0,
                            key("NSFont"): PlatformPDFFont(size: 20, isBold: true), key("Alignment"): PlatformPDFAlignment.trailing],
                           range: NSRange(location: 3, length: 2))
        let content = try self.text(try XCTUnwrap(make(text, fonts)))
        XCTAssertTrue(content.contains("/F1 12 Tf 1 0 0 rg 0 Tc 1 0 0 1 36 "))
        XCTAssertTrue(content.contains("/F2 20 Tf 1 0 0 rg 2 Tc 1 0 0 1 544 "))
        XCTAssertTrue(content.contains("0 1 0 rg 544 "))
        XCTAssertEqual(content.components(separatedBy: " re f").count - 1, 2)
    }

    func testAnItalicTheSystemLacksIsSlanted() throws {
        let fonts = try fonts(PDFTestFont(characters: "ab"))
        let text = NSMutableAttributedString(string: "a\nb")
        text.addAttribute(NSAttributedString.Key("NSFont"), value: PlatformPDFFont(size: 12, isItalic: true), range: NSRange(location: 2, length: 1))
        let content = try self.text(try XCTUnwrap(make(text, fonts)))
        XCTAssertTrue(content.contains("1 0 0 1 36 "))
        XCTAssertTrue(content.contains("1 0 0.2 1 36 "))
    }
}

private struct PDFTestFont {
    var family = "Test"
    var style = "Book"
    let characters: String
    var advance = 500

    func bytes() -> [UInt8] {
        let scalars = Array(characters.unicodeScalars)
        let count = scalars.count + 1
        let square = TestFont.words([1, 0, 0, 400, 700, 3, 0]) + [1, 1, 1, 1] + TestFont.words([0, 400, 0, -400, 0, 0, 700, 0])
        var head = [UInt8](repeating: 0, count: 54)
        head.replaceSubrange(18 ..< 20, with: TestFont.words([1000]))
        head.replaceSubrange(36 ..< 44, with: TestFont.words([0, -200, 500, 800]))
        let hhea = TestFont.number(0x10000, 4) + TestFont.words([800, -200, 0]) + [UInt8](repeating: 0, count: 24) + TestFont.words([count])
        var metrics = [UInt8](repeating: 0, count: 96)
        metrics.replaceSubrange(0 ..< 2, with: TestFont.words([4]))
        var sorted = scalars.enumerated().map { (Int($0.element.value), $0.offset + 1) }
        sorted.sort { $0.0 < $1.0 }
        let groups = sorted.flatMap { TestFont.number($0.0, 4) + TestFont.number($0.0, 4) + TestFont.number($0.1, 4) }
        let map = TestFont.words([0, 1, 3, 10]) + TestFont.number(12, 4) + TestFont.words([12, 0]) + TestFont.number(16 + groups.count, 4) + TestFont.number(0, 4) + TestFont.number(sorted.count, 4) + groups
        let texts = [family, style].map { TestFont.words($0.utf16.map { Int($0) }) }
        let names = TestFont.words([0, 3, 42]) + TestFont.words([3, 1, 0x409, 1, texts[0].count, 0]) + TestFont.words([3, 1, 0x409, 2, texts[1].count, texts[0].count]) + TestFont.words([3, 1, 0x409, 6, texts[0].count, 0]) + texts.joined()
        let tables: [(String, [UInt8])] = [
            ("name", names), ("OS/2", metrics), ("cmap", map), ("glyf", (0 ..< count).flatMap { _ in square }), ("head", head), ("hhea", hhea),
            ("hmtx", (0 ..< count).flatMap { _ in TestFont.words([advance, 0]) }), ("loca", TestFont.words((0 ... count).map { $0 * square.count / 2 })),
            ("maxp", TestFont.number(0x5000, 4) + TestFont.words([count])),
        ]
        return TestFont.sfnt(tables)
    }
}
