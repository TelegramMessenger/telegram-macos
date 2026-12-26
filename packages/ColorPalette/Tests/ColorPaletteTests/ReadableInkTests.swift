import ColorPalette
import Colors
import PlatformServices
import XCTest

final class ReadableInkTests: XCTestCase {
    private func contrast(_ first: PlatformColor, _ second: PlatformColor) -> CGFloat {
        func luminance(_ color: PlatformColor) -> CGFloat {
            let parts = [16, 8, 0].map { (shift: UInt32) -> CGFloat in
                let part = CGFloat(color.rgb >> shift & 0xff) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let pair = [luminance(first), luminance(second)]
        return (pair.max()! + 0.05) / (pair.min()! + 0.05)
    }

    func testTheInkCanBeReadOnEveryColor() {
        let steps = stride(from: UInt32(0), through: 255, by: 15)
        for red in steps {
            for green in steps {
                for blue in steps {
                    let ground = PlatformColor(rgb: red << 16 | green << 8 | blue)
                    XCTAssertGreaterThan(contrast(ground.readableInk, ground), 2, ground.hexString)
                }
            }
        }
    }

    func testTheInkOfKnownColors() {
        let black: [UInt32] = [0xffcc00, 0xffac04, 0x63da6e, 0x8ed1fc, 0xffffff], white: [UInt32] = [0x2481cc, 0x2ea6ff, 0xff3b30, 0xeba239, 0x00c2ed, 0x000000]
        XCTAssertEqual(black.map { PlatformColor(rgb: $0).readableInk.rgb }, black.map { _ in 0x000000 })
        XCTAssertEqual(white.map { PlatformColor(rgb: $0).readableInk.rgb }, white.map { _ in 0xffffff })
    }

    func testTextsOfAThemeCanBeReadOnTheirColor() throws {
        let own = [whitePalette, dayClassicPalette, nightAccentPalette, darkPalette, systemPalette, monochromePalette, monochromeDarkPalette]
        let chosen = [0xffcc00, 0x63da6e, 0xb4c0ff].flatMap { accent in own.map { $0.withAccentColor(PaletteAccentColor(PlatformColor(rgb: accent))) } }
        for palette in own + chosen {
            let colors = palette.documentColors
            for ground in ["accent", "green", "red"] {
                let ink = try XCTUnwrap(colors[ground + "Text"]), color = try XCTUnwrap(colors[ground])
                XCTAssertGreaterThan(contrast(ink, color), 2, "\(palette.name) \(ground) \(color.hexString)")
            }
            XCTAssertEqual(colors["greenText"]?.rgb, palette.greenUI.readableInk.rgb, palette.name)
            XCTAssertEqual(colors["redText"]?.rgb, palette.redUI.readableInk.rgb, palette.name)
        }
    }
}
