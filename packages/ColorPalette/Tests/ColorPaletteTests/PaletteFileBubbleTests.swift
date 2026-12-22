import XCTest
import Colors
import PlatformServices
@testable import ColorPalette

final class PaletteFileBubbleTests: XCTestCase {
    func testThePaletteFileKeepsTheOutgoingBubbleGradient() {
        let colors = [PlatformColor(red: 0.6, green: 0.1, blue: 0.2, alpha: 1), PlatformColor(red: 0.2, green: 0.1, blue: 0.6, alpha: 1)]
        let palette = nightAccentPalette.withAccentColor(PaletteAccentColor(PlatformColor(red: 0.9, green: 0.3, blue: 0.4, alpha: 1), colors))
        let line = palette.toString.split(separator: "\n").first { $0.hasPrefix("bubbleBackground_outgoing = ") }
        XCTAssertNotNil(line, "theme files and exports carry the user's own bubble colors, which are a list, not a single color")
        XCTAssertEqual(line.map { String($0.dropFirst("bubbleBackground_outgoing = ".count)).split(separator: ",").count }, palette.bubbleBackground_outgoing.count)
        XCTAssertEqual(line.map { String($0.dropFirst("bubbleBackground_outgoing = ".count)).split(separator: ",").map(String.init) }, palette.bubbleBackground_outgoing.map { $0.hexString.lowercased() })
    }

    func testWallpaperCopyKeepsTheDerivedPalette() {
        let accent = PlatformColor(red: 0.7, green: 0.2, blue: 0.4, alpha: 1)
        let light = PlatformColor(red: 0.95, green: 0.9, blue: 0.8, alpha: 1)
        let dark = PlatformColor(red: 0.15, green: 0.2, blue: 0.25, alpha: 1)
        for parent in [dayClassicPalette, nightAccentPalette, monochromePalette] {
            for gradient in [[light, dark], [dark, light], []] {
                for disableTint in [false, true] {
                    let palette = parent.withAccentColor(.init(accent, gradient), disableTint: disableTint)
                    let derived = palette.withUpdatedWallpaper(.color(light))
                    XCTAssertEqual(derived.parent, palette.parent)
                    XCTAssertEqual(derived.name, palette.name)
                    XCTAssertEqual(derived.wallpaper, .color(light))
                    XCTAssertEqual(derived.bubbleBackground_outgoing, palette.bubbleBackground_outgoing)
                    XCTAssertEqual(derived.colorSignature, palette.colorSignature)
                }
            }
        }
    }

    func testAccentUpdatesKeepTheContrastOfEachOutgoingGradient() {
        let accent = PlatformColor(rgb: 0x6341b0)
        let light = PlatformColor(rgb: 0xf8ebe3)
        let dark = PlatformColor(rgb: 0x191931)
        for (colors, lightFirst) in [([light, dark], true), ([dark, light], false)] {
            let palette = nightAccentPalette.withAccentColor(.init(accent, colors))
            XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.argb), colors.map(\.argb))
            XCTAssertEqual(palette.textBubble_outgoing.argb, lightFirst ? 0xff000000 : 0xffffffff)
            XCTAssertEqual(palette.fileActivityForegroundBubble_outgoing.argb, lightFirst ? 0xffffffff : accent.argb)
            for color in [palette.accent, palette.badge, palette.fileActivityBackground, palette.chatReplyTitle,
                          palette.waveformForeground, palette.webPreviewActivity] {
                XCTAssertEqual(color.argb, accent.argb)
            }
            let untinted = nightAccentPalette.withAccentColor(.init(accent, colors), disableTint: true)
            XCTAssertEqual(untinted.background.argb, nightAccentPalette.background.argb)
            XCTAssertNotEqual(palette.background.argb, untinted.background.argb)
            XCTAssertEqual(palette.bubbleBackground_outgoing, untinted.bubbleBackground_outgoing)
        }
    }
}
