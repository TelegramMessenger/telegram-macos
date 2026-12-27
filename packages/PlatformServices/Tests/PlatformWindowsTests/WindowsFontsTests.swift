import FontFixtures
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsFontsTests: XCTestCase {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("windows-fonts-\(UUID().uuidString)")

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func fonts(_ files: [String: [UInt8]]) throws -> WindowsFonts {
        for (name, bytes) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes).write(to: file)
        }
        return WindowsFonts(environment: ["localappdata": root.appendingPathComponent("user").path, "SystemRoot": root.appendingPathComponent("windows").path])
    }

    private func font(_ family: String, style: String = "Regular", advance: Int = 500, _ characters: String) -> [UInt8] {
        var font = TestFont(family: family, style: style, postScript: family.filter { $0 != " " } + "-" + style, advance: advance)
        for scalar in characters.unicodeScalars { font.add(scalar) }
        return font.bytes()
    }

    func testTheFontsOfTheUserAndOfWindowsAreFound() throws {
        let collection = [font("First", advance: 200, "a"), font("Second", advance: 300, "a")], header = 12 + 4 * collection.count
        let faces = TestFont.collectionHeader(count: collection.count, size: collection[0].count) + collection.enumerated().flatMap { TestFont.moved($0.element, by: header + $0.offset * collection[0].count) }
        let fonts: any PlatformFonts = try fonts(["windows/Fonts/segoeui.ttf": font("Segoe UI", "ab"), "windows/Fonts/segoeuib.ttf": font("Segoe UI", style: "Bold", advance: 900, "a"),
                               "windows/Fonts/both.TTC": faces, "user/Microsoft/Windows/Fonts/own.otf": font("Own", advance: 700, "a"), "windows/other.ttf": font("Other", advance: 100, "a")])
        XCTAssertEqual(fonts.typeface(named: nil, size: 10).width(of: "ab"), 10)
        XCTAssertEqual(fonts.typeface(named: "Own", size: 10).width(of: "a"), 7)
        XCTAssertEqual(fonts.typeface(named: "Second", size: 10).width(of: "a"), 3)
        XCTAssertEqual(fonts.typeface(named: "Other", size: 10).width(of: "a"), 5)
        XCTAssertEqual(fonts.typeface(named: "Helvetica", size: 10).runs(in: "a").map(\.font), ["Segoe UI"])
    }

    func testACharacterIsLookedForInTheOtherFontsOfWindows() throws {
        let fonts = try fonts(["windows/Fonts/segoeui.ttf": font("Segoe UI", "a"), "windows/Fonts/seguiemj.ttf": font("Segoe UI Emoji", advance: 1300, "😀♪"),
                               "windows/Fonts/seguisym.ttf": font("Segoe UI Symbol", advance: 800, "♪⟟"), "windows/Fonts/malgun.ttf": font("Malgun Gothic", advance: 900, "한⟟")])
        let text = fonts.typeface(named: nil, size: 10)
        XCTAssertEqual(text.runs(in: "a😀⟟한").map(\.font), ["Segoe UI", "AppleColorEmoji", "Segoe UI Symbol", "Malgun Gothic"])
        XCTAssertEqual(text.runs(in: "♪").map(\.font), ["AppleColorEmoji"])
        XCTAssertEqual(text.width(of: "⟟한"), 17)
        XCTAssertTrue(text.renders("⟟한"))
        XCTAssertFalse(text.renders("b"))
        XCTAssertEqual(fonts.typeface(named: "AppleColorEmoji", size: 10).runs(in: "⟟").map(\.font), ["Segoe UI Symbol"])
    }

    func testWithoutFontsTheHeadlessAnswerStays() {
        let fonts = WindowsFonts(environment: [:]), headless = Platform.headless().fonts
        for name in [nil, "Segoe UI", "AppleColorEmoji"] { XCTAssertEqual(fonts.typeface(named: name, size: 10).width(of: "a👩‍🚀"), headless.typeface(named: name, size: 10).width(of: "a👩‍🚀")) }
    }

    func testAPageGetsTheFileOfTheFontOfWindows() throws {
        func outlined(_ family: String) -> [UInt8] {
            var font = TestFont(family: family, postScript: family.filter { $0 != " " } + "-Regular", advance: 500)
            font.hasOutlines = true
            font.add("a")
            return font.bytes()
        }
        let fonts: any PlatformFonts = try fonts(["windows/Fonts/system.ttf": outlined("Segoe UI"), "user/Microsoft/Windows/Fonts/own.ttf": outlined("Own Family"), "windows/Fonts/plain.ttf": font("Arial", "a")])
        func name(_ font: PlatformPDFFont) -> String? { fonts.fontFile(for: font).map { ($0.path as NSString).lastPathComponent } }
        XCTAssertEqual(name(PlatformPDFFont(size: 12)), "system.ttf")
        XCTAssertEqual(name(PlatformPDFFont(name: "Own Family", size: 12)), "own.ttf")
        XCTAssertEqual(fonts.fontFile(containing: "a", for: PlatformPDFFont(size: 12)).map { ($0.path as NSString).lastPathComponent }, "system.ttf")
        XCTAssertNil(WindowsFonts(environment: [:]).fontFile(for: PlatformPDFFont(size: 12)))
    }

    func testAnEmptyFolderIsNotTheRootOfTheDrive() {
        XCTAssertEqual(WindowsFonts.directories(["LocalAppData": "", "SystemRoot": "C:\\Windows"]), ["C:/Windows/Fonts"])
    }

    func testAnEndlessFileIsNotRead() throws {
        let fonts = try fonts(["windows/Fonts/own.ttf": font("Own", advance: 700, "a"), "windows/Fonts/segoeui.ttf": font("Segoe UI", "a")])
        let file = try FileHandle(forWritingTo: root.appendingPathComponent("windows/Fonts/own.ttf"))
        file.truncateFile(atOffset: 1 << 28 + 1)
        file.closeFile()
        XCTAssertEqual(fonts.typeface(named: "Own", size: 10).runs(in: "a").map(\.font), ["Segoe UI"])
    }

    #if os(Windows)
    func testTheFontsOfThisComputerDrawOneEmojiAsOnePicture() throws {
        let fonts = WindowsFonts(), emoji = fonts.typeface(named: "AppleColorEmoji", size: 10), text = fonts.typeface(named: nil, size: 10)
        guard emoji.glyphCount > 0 else { throw XCTSkip("no emoji font") }
        let width = emoji.width(of: "😀"), isWindows10 = ProcessInfo.processInfo.operatingSystemVersion.patchVersion < 22000
        for value in ["👍🏽", "👩🏽‍🚀", "1️⃣", "👩‍❤️‍👨", "👨🏻‍❤️‍💋‍👨🏿"] where !isWindows10 || value != "1️⃣" {
            let glyphs = emoji.runs(in: value).flatMap(\.glyphs)
            XCTAssertTrue(glyphs.count == 1 || glyphs.allSatisfy { emoji.glyphName($0)?.hasPrefix("silhouette.") == true }, value)
            XCTAssertEqual(emoji.width(of: value), width, accuracy: isWindows10 ? 1.5 : 0.01, value)
        }
        XCTAssertEqual(emoji.glyphCount(in: "😀🏽"), 2)
        XCTAssertTrue(text.renders("Привет, 你好 ⟟"))
        XCTAssertFalse(text.renders("\u{10FFFE}"))
    }
    #endif
}
