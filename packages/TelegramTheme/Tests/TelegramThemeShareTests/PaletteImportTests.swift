import ColorPalette
import TelegramThemeShare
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
}
