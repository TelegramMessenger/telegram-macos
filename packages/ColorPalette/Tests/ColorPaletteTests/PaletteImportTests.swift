import ColorPalette
import Colors
import XCTest

final class PaletteImportTests: XCTestCase {
    func testOverridesAndLegacyColorFallbacks() throws {
        let palette = try XCTUnwrap(importPalette(contents: """
          // name = ignored
          name = Custom=Night
          parent = Night Blue
          isDark = 1
          tinted = 1
          wallpaper = https://t.me/bg/sample?mode=blur
          text = #123456:2
          grayText = #123456:bad
          link = #123456:-0.5
          accentIcon = #001122
          blueIcon = #eeffff
          blueIconBubble_incoming = #334455
          bubbleBackgroundTop_outgoing = #112233
          bubbleBackgroundBottom_outgoing = #445566
          """))
        XCTAssertEqual(palette.name, "Custom=Night")
        XCTAssertEqual(palette.parent, .nightAccent)
        XCTAssertTrue(palette.isDark)
        XCTAssertTrue(palette.tinted)
        XCTAssertEqual(palette.wallpaper.toString, "https://t.me/bg/sample?mode=blur")
        XCTAssertEqual(palette.text.hexString, "#123456")
        XCTAssertEqual(palette.text.alphaComponent, 1)
        XCTAssertEqual(palette.grayText, palette.parent.palette.grayText)
        XCTAssertEqual(palette.link.alphaComponent, 1)
        XCTAssertEqual(palette.accentIcon.hexString, "#001122")
        XCTAssertEqual(palette.accentIconBubble_incoming.hexString, "#334455")
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.hexString), ["#112233", "#445566"])
    }

    func testMissingNameAndGradientPrecedence() throws {
        XCTAssertNil(importPalette(contents: "// name = Ignored\nbackground = #123456\n"))
        let palette = try XCTUnwrap(importPalette(contents: "name = Imported\nparent = unknown\nbubbleBackground_outgoing = #112233,#445566\nbubbleBackgroundTop_outgoing = #ffffff"))
        XCTAssertEqual(palette.parent, .dayClassic)
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.hexString), ["#112233", "#445566"])
    }

    func testLineEndingsAndRepeatedEntries() throws {
        let palette = try XCTUnwrap(importPalette(contents: "name = First\r\nname = Last\r\n\r\ntext = #112233\r\ntext = #445566\r\ntext = invalid\r\n"))
        XCTAssertEqual(palette.name, "Last")
        XCTAssertEqual(palette.text.hexString, "#445566")
    }

    func testExportedPalettesAreReadBack() throws {
        for palette in [whitePalette, nightAccentPalette, dayClassicPalette, darkPalette, monochromePalette, monochromeDarkPalette] {
            XCTAssertEqual(try XCTUnwrap(importPalette(contents: palette.toString)).toString, palette.toString)
        }
    }

    func testLongLinesAndLargeFilesAreIgnored() throws {
        let long = String(repeating: "x", count: 1024)
        let palette = try XCTUnwrap(importPalette(contents: "name = Short\nname = \(long)\nwallpaper = none\nwallpaper = https://t.me/bg/\(long)\n"))
        XCTAssertEqual(palette.name, "Short")
        XCTAssertEqual(palette.wallpaper, PaletteWallpaper.none)
        XCTAssertNil(importPalette(contents: "name = Large" + String(repeating: "\n", count: 1024 * 1024)))
    }

    func testReadingTimeGrowsWithTheFile() {
        let spaces = String(repeating: " ", count: 1 << 19), marks = String(repeating: "\u{301}\u{323}", count: 1 << 14)
        let start = Date()
        for line in ["\(spaces)text = #112233", "text = #112233\(spaces)", "text\(marks) = #112233"] {
            XCTAssertNotNil(importPalette(contents: "name = Test\n\(line)\n"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testWallpaperURLPrefixesIgnoreCase() throws {
        XCTAssertEqual(try XCTUnwrap(importPalette(contents: "name = Upper\nwallpaper = HTTPS://t.me/bg/Sample?mode=blur")).wallpaper, .url("HTTPS://t.me/bg/Sample?mode=blur"))
        XCTAssertEqual(try XCTUnwrap(importPalette(contents: "name = Host\nwallpaper = https://T.ME/bg/Sample")).wallpaper, .url("https://T.ME/bg/Sample"))
        XCTAssertEqual(try XCTUnwrap(importPalette(contents: "name = Bare\nwallpaper = T.ME/bg/Sample")).wallpaper, .url("T.ME/bg/Sample"))
        XCTAssertEqual(PaletteWallpaper("HTTP://t.me/bg/Sample"), .url("HTTP://t.me/bg/Sample"))
        XCTAssertNil(PaletteWallpaper("https://t.me/notbg/Sample"))
    }

    #if os(Windows)
    func testAPaletteOnAShareIsImported() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "this computer has no administrative share")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + " #1 100% тема.palette")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("name = Shared\ntext = #112233\n".utf8).write(to: file)
        for path in [file.path, "//localhost/" + file.path.replacingOccurrences(of: ":", with: "$")] {
            XCTAssertEqual(importPalette(path)?.name, "Shared", path)
        }
    }
    #endif
}
