import Colors
import PlatformServices
import TelegramRust
import XCTest
@testable import ColorPalette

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

    func testABrokenAnswerOfARuleIsNotTaken() throws {
        var input: [UInt8] = [0]
        input.append(list: [.black, .white, .white])
        let answer = try XCTUnwrap(telegram_palette_file_patched(PaletteRule.media.rawValue, input, input.count).bytes)
        XCTAssertEqual(ColorPalette.recolored(by: answer) { whitePalette[$0] }?.outgoing, [.black])
        for end in answer.indices {
            XCTAssertNil(ColorPalette.recolored(by: Array(answer[..<end])) { whitePalette[$0] }, "\(end)")
        }
        XCTAssertNil(ColorPalette.recolored(by: answer + [0]) { whitePalette[$0] })
        var wild = answer
        wild[8 + Int(answer[0]) * 33] = answer[0]
        XCTAssertNil(ColorPalette.recolored(by: wild) { whitePalette[$0] })
        XCTAssertNil(telegram_palette_file_patched(99, input, input.count).bytes)
        XCTAssertNil(ColorPalette.ruled(.accent, given: []) { whitePalette[$0] })
    }

    func testAnAccentOfAWiderSpaceIsReadInSRGB() {
        let accent = PlatformColor(space: .displayP3, components: [0.4, 0.25, 0.7, 1])
        let (wide, standard) = (dayClassicPalette.withAccentColor(PaletteAccentColor(accent)), dayClassicPalette.withAccentColor(PaletteAccentColor(accent.sRGB)))
        XCTAssertEqual(wide.accent.hexString, "#6C3EB9")
        XCTAssertEqual(wide.colors, standard.colors)
        XCTAssertEqual(wide.outgoing, standard.outgoing)
    }

    func testWallpaperURLPrefixesIgnoreCase() {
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
