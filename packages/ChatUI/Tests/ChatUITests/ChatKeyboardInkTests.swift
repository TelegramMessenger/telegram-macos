@testable import ChatInputPanel
import ColorPalette
import Colors
import LoomCore
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest

final class ChatKeyboardInkTests: XCTestCase {
    func testEveryColoredButtonOfABotGetsTheInkOfItsColor() throws {
        UITestBootstrap.install()
        let rows = [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Start", titleWhenForwarded: nil, action: .text, style: nil)])]
        for palette in [whitePalette, dayClassicPalette, nightAccentPalette, dayClassicPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xffcc00)))] {
            let theme = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
            guard case let .record(content) = ChatInputPartScreen.keyboardContent(rows, theme: theme, images: nil), case let .record(styles)? = content["styles"] else { return XCTFail(palette.name) }
            for (style, color) in [(ReplyMarkupButton.Style.Color.primary, palette.accent), (.danger, palette.redUI), (.success, palette.greenUI)] {
                guard case let .record(fields)? = styles[String(style.rawValue)] else { return XCTFail(palette.name) }
                XCTAssertEqual(fields["ink"], .string(color.readableInk.loomSRGBHex(uppercase: false)), "\(palette.name) \(style)")
            }
        }
    }
}
