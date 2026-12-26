import Colors
import XCTest
import Foundation
import ColorPalette
import Strings
import TelegramTheme
import ThemeSettings
import TelegramUtils
import ChatUI

final class ChatReactionsChipContrastTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func luminance(_ color: PlatformColor) -> CGFloat {
        let rgb = color.sRGB
        func channel(_ value: CGFloat) -> CGFloat {
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
    }

    private func flatten(_ color: PlatformColor, over background: PlatformColor) -> PlatformColor {
        let top = color.sRGB
        let bottom = background.sRGB
        let alpha = top.alphaComponent
        return PlatformColor(red: top.redComponent * alpha + bottom.redComponent * (1 - alpha),
                       green: top.greenComponent * alpha + bottom.greenComponent * (1 - alpha),
                       blue: top.blueComponent * alpha + bottom.blueComponent * (1 - alpha), alpha: 1)
    }

    private func contrast(_ text: PlatformColor, _ chip: PlatformColor, over background: PlatformColor) -> CGFloat {
        let plate = flatten(chip, over: background)
        let values = [luminance(flatten(text, over: plate)), luminance(plate)]
        return (values.max()! + 0.05) / (values.min()! + 0.05)
    }

    func testUnselectedCountsStayLegibleInDarkAndKeepTheAccentInLight() {
        for palette in [nightAccentPalette, darkPalette, monochromeDarkPalette, systemPalette, dayClassicPalette, whitePalette] {
            let presentation = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
            let placements: [(ChatItemRenderType, Bool, PlatformColor)] = [
                (.bubble, true, presentation.colors.chatBackground),
                (.bubble, false, presentation.colors.bubbleBackground_incoming),
                (.list, false, presentation.colors.background),
            ]
            for (renderType, isOutOfBounds, background) in placements {
                let chip = ChatReactionsLayout.Theme.Current(theme: presentation, renderType: renderType, isIncoming: true, isOutOfBounds: isOutOfBounds, hasWallpaper: false, isStars: false)
                if palette.isDark {
                    XCTAssertGreaterThanOrEqual(contrast(chip.textColor, chip.bgColor, over: background), 4.5, "\(palette.name) \(renderType) \(isOutOfBounds)")
                } else {
                    XCTAssertEqual(chip.textColor, presentation.colors.accent, palette.name)
                }
                let stars = ChatReactionsLayout.Theme.Current(theme: presentation, renderType: renderType, isIncoming: true, isOutOfBounds: isOutOfBounds, hasWallpaper: false, isStars: true)
                XCTAssertEqual(stars.textColor, GOLD, palette.name)
            }
        }
    }

    func testChipColorsForEachPlacementAndReactionKind() {
        let yellow = PaletteAccentColor(PlatformColor(0xffcc00))
        for palette in [dayClassicPalette, nightAccentPalette, dayClassicPalette.withAccentColor(yellow), nightAccentPalette.withAccentColor(yellow)] {
            let theme = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
            for stars in [false, true] {
                let selected = stars ? GOLD : theme.colors.accent
                let inactive = stars ? GOLD : palette.isDark ? theme.colors.text : theme.colors.accent
                let highlighted = stars ? GOLD.withAlphaComponent(0.2) : theme.colors.accent.withAlphaComponent(0.15)
                let onSelection = stars ? PlatformColor(0xffffff) : theme.colors.underSelectedColor
                let outgoing = theme.chat.bubble(false, true).grayText
                let placements: [(ChatItemRenderType, Bool, Bool, Bool, PlatformColor, PlatformColor, PlatformColor, PlatformColor)] = [
                    (.list, false, true, true, highlighted, inactive, selected, onSelection),
                    (.bubble, true, false, true, highlighted, inactive, selected, onSelection),
                    (.bubble, false, false, false, outgoing.withAlphaComponent(0.15), outgoing, stars ? GOLD : outgoing, stars ? onSelection : theme.colors.blendedOutgoingColors),
                    (.bubble, false, true, true, theme.blurServiceColor, theme.chatServiceItemTextColor, selected, onSelection),
                    (.bubble, true, true, false, stars ? highlighted : theme.colors.grayIcon.withAlphaComponent(0.3), inactive, selected, onSelection),
                ]
                for (render, incoming, outside, wallpaper, background, text, selection, selectedText) in placements {
                    let chip = ChatReactionsLayout.Theme.Current(theme: theme, renderType: render, isIncoming: incoming, isOutOfBounds: outside, hasWallpaper: wallpaper, isStars: stars)
                    XCTAssertEqual([chip.bgColor, chip.textColor, chip.selectedColor, chip.textSelectedColor],
                                   [background, text, selection, selectedText])
                    XCTAssertEqual(chip.reactionSize, CGSize(width: 16, height: 16))
                    XCTAssertEqual(chip.overlay, render == .bubble && outside && wallpaper)
                }
            }
        }
    }
}
