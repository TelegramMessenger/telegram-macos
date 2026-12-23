import AppKit
import ColorPalette
import SwiftSignalKit
import TelegramTheme
import ThemeSettings
import LoomAppKit; import Colors; import FoundationUtils
import XCTest

final class ThemeThumbnailTests: XCTestCase {
    func testThemePreviewsPreserveDimensionsAndDeliverOnce() {
        let previousScale = System.backingScale
        System.updateScaleFactor(1)
        defer { System.updateScaleFactor(previousScale) }
        installPreviewArtwork()

        let color: UInt32 = 0xff456789
        let palette = dayClassicPalette
        let previews: [(CGSize, Signal<CGImage, NoError>)] = [
            (CGSize(width: 80, height: 55), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [])),
            (CGSize(width: 132, height: 86), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [], source: .widget)),
            (CGSize(width: 70, height: 80), chatThemeThumbnailBackground(palette: palette, bubbled: true, backgroundMode: .color(color: PlatformColor(argb: color).cgColor))),
        ]
        for (dimensions, preview) in previews {
            let complete = expectation(description: "Preview \(dimensions)")
            var results = 0
            let disposable = preview.start(next: { image in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(image.size, dimensions)
                XCTAssertEqual(NSBitmapImageRep(cgImage: image).colorAt(x: 0, y: 0)?.alphaComponent, 1)
                results += 1
            }, completed: { complete.fulfill() })
            wait(for: [complete], timeout: 5)
            disposable.dispose()
            XCTAssertEqual(results, 1)
        }
    }

    func testPlainBackgroundContainsNoPrecomposedMessageArtwork() {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        installPreviewArtwork()
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            for palette in [dayClassicPalette, darkPalette] {
                let complete = expectation(description: "Plain thumbnail at \(scale)x")
                let preview = themeThumbnailBackground(palette: palette, bubbled: false, wallpaper: .none, emoticonThemes: [])
                let disposable = preview.start(next: { image in
                    let pixels = NSBitmapImageRep(cgImage: image)
                    func sample(_ x: Int, _ y: Int) -> UInt32? {
                        (pixels.colorAt(x: x * Int(scale), y: y * Int(scale))).map { PlatformColor($0).argb }
                    }
                    XCTAssertEqual(image.width, 80 * Int(scale))
                    XCTAssertEqual(image.height, 55 * Int(scale))
                    let background = sample(25, 26)
                    XCTAssertNotNil(background)
                    for top in [7, 31] {
                        XCTAssertEqual(sample(17, top + 8), background)
                        XCTAssertEqual(sample(40, top + 4), background)
                        XCTAssertEqual(sample(69, top + 12), background)
                    }
                }, completed: { complete.fulfill() })
                wait(for: [complete], timeout: 5)
                disposable.dispose()
            }
        }
    }

    func testFullThemePreviewKeepsSolidWallpaperAndPlainChatCanvas() {
        let previousScale = System.backingScale
        System.updateScaleFactor(1)
        defer { System.updateScaleFactor(previousScale) }
        installPreviewArtwork()

        let blue = PlatformColor(rgb: 0x456789)
        let red = PlatformColor(rgb: 0x894567)
        let palette = dayClassicPalette
        let plain = renderThemePreview(for: palette, wallpaper: .none, backgroundMode: .color(color: blue.cgColor), artwork: { TelegramThemeHooks.shared.image($0) })
        let ignored = renderThemePreview(for: palette, wallpaper: .none, backgroundMode: .color(color: red.cgColor), artwork: { TelegramThemeHooks.shared.image($0) })
        let wallpaper = renderThemePreview(for: palette, wallpaper: .color(blue.argb), backgroundMode: .color(color: blue.cgColor), artwork: { TelegramThemeHooks.shared.image($0) })

        func color(_ image: CGImage) -> UInt32? {
            NSBitmapImageRep(cgImage: image).colorAt(x: 260, y: 105).map { PlatformColor($0).argb }
        }
        XCTAssertEqual(wallpaper.size, CGSize(width: 320, height: 320))
        XCTAssertEqual(color(plain), color(ignored))
        XCTAssertNotEqual(color(plain), color(wallpaper))
    }

    func testFullPreviewBubblePlacementAndGradientDirection() throws {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        installPreviewArtwork()
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            for stops in ["#ff0000", "#ff0000,#0000ff"] {
                let palette = try XCTUnwrap(importPalette(contents: "name = Preview\nbubbleBackground_incoming = #00ff00\nbubbleBackground_outgoing = \(stops)"))
                let image = renderThemePreview(for: palette, wallpaper: .color(0xff000000), backgroundMode: .color(color: .black), artwork: { TelegramThemeHooks.shared.image($0) })
                let pixels = NSBitmapImageRep(cgImage: image)
                func sample(_ x: Int, _ y: Int) throws -> PlatformColor {
                    PlatformColor(try XCTUnwrap(pixels.colorAt(x: x * Int(scale), y: y * Int(scale))?.usingColorSpace(.sRGB)))
                }
                XCTAssertGreaterThan(try sample(85, 215).greenComponent, 0.9)
                XCTAssertLessThan(try sample(85, 231).greenComponent, 0.1)
                let top = try sample(235, 233)
                let bottom = try sample(235, 256)
                XCTAssertGreaterThan(top.redComponent, top.blueComponent)
                if stops.contains(",") {
                    XCTAssertGreaterThan(bottom.blueComponent, bottom.redComponent)
                } else {
                    XCTAssertEqual(top.argb, bottom.argb)
                }
            }
        }
    }

    private func installPreviewArtwork() {
        let image = LoomRaster.image(in: CGSize(width: 14, height: 9).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 14, height: 9)] context in
            context.setFillColor(PlatformColor.white.cgColor)
            context.fill(size.bounds)
        })!
        let artwork = NSImage(cgImage: image, size: image.size)
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(artwork) }, icons: generateIcons(from:bubbled:),
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    }
}
