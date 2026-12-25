import ColorPalette
import Colors
import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import ThemeSettings
import XCTest

extension LoomImage.Pixels {
    subscript(x: Int, y: Int) -> PlatformColor? {
        guard (0 ..< width).contains(x), (0 ..< height).contains(y) else { return nil }
        let rgba = premultipliedRGBA
        let offset = rgba.startIndex + (y * width + x) * 4
        let alpha = CGFloat(rgba[offset + 3])
        guard alpha > 0 else { return .clear }
        func channel(_ index: Int) -> CGFloat { CGFloat(rgba[offset + index]) / alpha }
        return PlatformColor(red: channel(0), green: channel(1), blue: channel(2), alpha: alpha / 255)
    }
}

final class ThemeThumbnailTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testThemePreviewsPreserveDimensionsAndDeliverOnce() throws {
        try installPreviewArtwork(scale: 1)
        let color: UInt32 = 0xff456789
        let palette = dayClassicPalette
        let previews: [(CGSize, Signal<LoomPixelImage, NoError>)] = [
            (CGSize(width: 80, height: 55), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [])),
            (CGSize(width: 132, height: 86), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [], source: .widget)),
            (CGSize(width: 70, height: 80), chatThemeThumbnailBackground(palette: palette, bubbled: true, backgroundMode: .color(color: LoomTheme.rgb(color)))),
        ]
        for (dimensions, preview) in previews {
            let complete = expectation(description: "Preview \(dimensions)")
            var results = 0
            let disposable = preview.start(next: { image in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(image.pixelSize, dimensions)
                XCTAssertEqual(LoomImage(image).pixels?[0, 0]?.alpha, 1)
                results += 1
            }, completed: { complete.fulfill() })
            wait(for: [complete], timeout: 5)
            disposable.dispose()
            XCTAssertEqual(results, 1)
        }
    }

    func testPlainBackgroundContainsNoPrecomposedMessageArtwork() throws {
        try installPreviewArtwork()
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            for palette in [dayClassicPalette, darkPalette] {
                let complete = expectation(description: "Plain thumbnail at \(scale)x")
                let preview = themeThumbnailBackground(palette: palette, bubbled: false, wallpaper: .none, emoticonThemes: [])
                let disposable = preview.start(next: { image in
                    let pixels = LoomImage(image).pixels
                    func sample(_ x: Int, _ y: Int) -> UInt32? { pixels?[x * Int(scale), y * Int(scale)]?.argb }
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

    func testFullThemePreviewKeepsSolidWallpaperAndPlainChatCanvas() throws {
        try installPreviewArtwork(scale: 1)
        let blue: UInt32 = 0xff456789
        let palette = dayClassicPalette
        let plain = renderThemePreview(for: palette, wallpaper: .none, backgroundMode: .color(color: LoomTheme.rgb(blue)), artwork: TelegramThemeHooks.shared.image)
        let ignored = renderThemePreview(for: palette, wallpaper: .none, backgroundMode: .color(color: LoomTheme.rgb(0x894567)), artwork: TelegramThemeHooks.shared.image)
        let wallpaper = renderThemePreview(for: palette, wallpaper: .color(blue), backgroundMode: .color(color: LoomTheme.rgb(blue)), artwork: TelegramThemeHooks.shared.image)
        func color(_ image: LoomPixelImage) throws -> UInt32 { try XCTUnwrap(LoomImage(image).pixels?[260, 105]).argb }
        XCTAssertEqual(wallpaper.pixelSize, CGSize(width: 320, height: 320))
        let canvas = try color(plain)
        XCTAssertEqual(canvas, try color(ignored))
        XCTAssertNotEqual(canvas, try color(wallpaper))
    }

    func testFullPreviewBubblePlacementAndGradientDirection() throws {
        try installPreviewArtwork()
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            for stops in ["#ff0000", "#ff0000,#0000ff"] {
                let palette = try XCTUnwrap(importPalette(contents: "name = Preview\nbubbleBackground_incoming = #00ff00\nbubbleBackground_outgoing = \(stops)"))
                let image = renderThemePreview(for: palette, wallpaper: .color(0xff000000), backgroundMode: .color(color: LoomTheme.rgb(0)), artwork: TelegramThemeHooks.shared.image)
                let pixels = try XCTUnwrap(LoomImage(image).pixels)
                func sample(_ x: Int, _ y: Int) throws -> PlatformColor { try XCTUnwrap(pixels[x * Int(scale), y * Int(scale)]) }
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

    private func installPreviewArtwork(scale: CGFloat = System.backingScale) throws {
        let previousScale = System.backingScale
        addTeardownBlock { System.updateScaleFactor(previousScale) }
        System.updateScaleFactor(scale)
        let (width, height) = try XCTUnwrap(LoomRuntimeLimits.bitmap(width: 14, height: 9, scale: scale))
        let white = [UInt8](repeating: 255, count: width * height * 4)
        let image = try XCTUnwrap(LoomBitmap.image(white, width: width, height: height, bytesPerRow: width * 4, space: deviceColorSpace))
        let artwork = LoomImage(image, size: image.pixelSize)
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in artwork }, icons: generateIcons(from:bubbled:),
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    }
}
