import FontFixtures
import Foundation
import TelegramRust
import XCTest
@testable import PlatformServices

final class PortablePDFTests: FolderTestCase {
    private func fonts(_ fonts: TestFont...) throws -> InstalledFonts {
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
        try XCTUnwrap(make(NSAttributedString(string: text), fonts(TestFont(characters: characters))))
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
        let fonts = try fonts(TestFont(characters: "word "))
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
        let faces = [TestFont(family: "Next", characters: "a"), TestFont(characters: "b")].map { $0.bytes() }
        XCTAssertEqual(try make(NSAttributedString(string: "b"), folder(["faces.ttc": TestFont.collection(faces)])), try make("b", "b"))
    }

    func testAFontReachedThroughALinkIsRead() throws {
        let fonts = try fonts(), font = try writeFile("font.data", TestFont(characters: "a").bytes()).path
        let folder = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.pathExtension.isEmpty })
        guard (try? FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("link.ttf").path, withDestinationPath: font)) != nil else { throw XCTSkip("Creating symbolic links is unavailable on this host") }
        XCTAssertNotNil(make(NSAttributedString(string: "a"), fonts))
    }

    func testStylesAreDrawn() throws {
        let fonts = try fonts(TestFont(characters: "ab"), TestFont(style: "Bold", characters: "ab", advance: 700))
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
        let fonts = try fonts(TestFont(characters: "ab"))
        let text = NSMutableAttributedString(string: "a\nb")
        text.addAttribute(NSAttributedString.Key("NSFont"), value: PlatformPDFFont(size: 12, isItalic: true), range: NSRange(location: 2, length: 1))
        let content = try self.text(try XCTUnwrap(make(text, fonts)))
        XCTAssertTrue(content.contains("1 0 0 1 36 "))
        XCTAssertTrue(content.contains("1 0 0.2 1 36 "))
    }
}
