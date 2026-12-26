import Colors; import Foundation
import ColorPalette
import LoomCore; import LoomGeometry; import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest

final class ThemePortableTests: XCTestCase {
    private let palettes = [whitePalette, darkPalette, dayClassicPalette, nightAccentPalette, systemPalette, monochromePalette, monochromeDarkPalette]

    private func picture(_ side: Int, _ value: UInt8 = 255) -> LoomPixelImage {
        var drawing = LoomPictureDrawing(size: CGSize(width: side, height: side), space: deviceColorSpace)
        drawing.fill(drawing.bounds, PlatformColor(red: CGFloat(value) / 255, green: 0, blue: 0).cgColor)
        return drawing.image()!
    }

    override func setUp() {
        #if !os(macOS)
        LoomPictureBackends.current = ThemeInkBackend()
        #endif
    }

    override func tearDown() {
        #if !os(macOS)
        LoomPictureBackends.current = nil
        #endif
    }

    func testPalettesAndTheirIconsHaveTheSameColorsOnEveryPlatform() throws {
        let known: [(ColorPalette, accent: UInt32, text: UInt32, background: UInt32, grayIcon: UInt32, red: UInt32)] = [
            (whitePalette, 0xff2481cc, 0xff000000, 0xffffffff, 0xff9e9e9e, 0xffff3b30),
            (dayClassicPalette, 0xff2481cc, 0xff000000, 0xffffffff, 0xff9e9e9e, 0xffff3b30),
            (darkPalette, 0xff0088ff, 0xffe9e9e9, 0xff292b36, 0xff8699a3, 0xffec6657),
            (nightAccentPalette, 0xff2ea6ff, 0xffffffff, 0xff18222d, 0xffb1c3d5, 0xffef5b5b),
        ]
        for (palette, accent, text, background, grayIcon, red) in known {
            XCTAssertEqual([palette.accent, palette.text, palette.background].map { PlatformColor($0.cgColor).argb }, [accent, text, background], palette.name)
            let icons = generateIcons(from: palette)
            let pixels: [(UInt32, UInt32)] = try [
                (mainColor(icons[.composeNewChat]), accent), (mainColor(icons[.dialogMuteImage]), grayIcon),
                (color(icons[.deleteItem], 0.5, 0.25), red), (color(icons[.deleteItem], 0.5, 0.5), 0xffffffff), (color(icons[.deleteItem], 0.01, 0.01), 0),
            ]
            for (index, (actual, expected)) in pixels.enumerated() {
                for shift: UInt32 in [0, 8, 16, 24] {
                    XCTAssertEqual(Int(actual >> shift & 255), Int(expected >> shift & 255), accuracy: 2, "\(palette.name) \(index)")
                }
            }
        }
    }

    func testPaletteColorsSurviveTheDrawingColor() {
        for palette in palettes {
            for color in [palette.accent, palette.text, palette.background, palette.grayText, palette.redUI, palette.greenUI, palette.bubbleBackground_incoming] + palette.bubbleBackground_outgoing {
                XCTAssertEqual(PlatformColor(color.cgColor).argb, color.argb, palette.name)
            }
        }
    }

    func testAThemeKeepsItsPaletteAndSolidWallpaper() {
        for palette in palettes {
            let theme = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(wallpaper: .color(0xff456789), associated: nil))
            XCTAssertEqual(theme.colors, palette)
            XCTAssertEqual(theme.fontSize, 13)
            guard case let .color(color) = theme.backgroundMode else { return XCTFail("Expected a color") }
            XCTAssertEqual(PlatformColor(color).argb, 0xff456789)
        }
    }

    func testTheDarkLookIsDarkWithADayThemeToo() {
        let day = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
        let night = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
        defer { setDefaultTheme() }
        telegramUpdateTheme(day, animated: false)
        XCTAssertFalse(theme.colors.isDark)
        XCTAssertEqual(darkAppearance.colors, nightAccentPalette)
        telegramUpdateTheme(night, animated: false)
        XCTAssertTrue(darkAppearance === night)
    }

    func testAvatarsAreKeptByTheirSizeAndPicture() {
        purgeImageCachesForMemoryPressure()
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        func cached(_ side: CGFloat) -> LoomPixelImage? {
            cachedEmptyPeerPhotoImage(peer, symbol: "A", color: .accent, size: CGSize(width: side, height: side), scale: 2, isForum: false, isMonoforum: false)
        }
        let image = picture(40)
        _ = cacheEmptyPeerPhoto(image: image, peerId: peer, symbol: "A", color: .accent, size: CGSize(width: 20, height: 20), scale: 2, isForum: false, isMonoforum: false).start()
        XCTAssertTrue(cached(20) === image)
        XCTAssertNil(cached(21))
        purgeImageCachesForMemoryPressure()
        XCTAssertNil(cached(20))
    }

    func testAPreparedWallpaperComesBackForTheSameSize() {
        purgeImageCachesForMemoryPressure()
        let wallpaper = Wallpaper.color(0xff102030), background = TableBackgroundMode.color(color: PlatformColor(0x102030).cgColor)
        cacheBackground(wallpaper, palette: darkPalette, size: CGSize(width: 300, height: 200), background: background)
        XCTAssertEqual(cachedBackground(wallpaper, palette: darkPalette, size: CGSize(width: 300, height: 200)), background)
        XCTAssertNil(cachedBackground(wallpaper, palette: darkPalette, size: CGSize(width: 900, height: 200)))
    }

    func testTheWallpaperThatWasOpenedLastStaysInTheCache() {
        purgeImageCachesForMemoryPressure()
        let size = NSSize(width: 1_131, height: 2_213)
        var decoded: [UInt32] = []
        func open(_ chat: UInt32) { autoreleasepool {
            let wallpaper = Wallpaper.color(0xff400000 + chat)
            guard cachedBackground(wallpaper, palette: darkPalette, size: size, scaleFactor: 1) == nil else { return }
            decoded.append(chat)
            let image = LoomPictureDrawing(size: CGSize(width: 2_560, height: 2_560), space: deviceColorSpace).image()!
            cacheBackground(wallpaper, palette: darkPalette, size: size, background: .background(image: LoomImage(image, size: size), intensity: nil, colors: nil, rotation: nil), scaleFactor: 1)
        } }
        for chat: UInt32 in 1 ... 4 { open(chat) }
        XCTAssertEqual(decoded, [1, 2, 3, 4])
        for _ in 0 ..< 5 { open(4); open(3) }
        XCTAssertEqual(decoded, [1, 2, 3, 4])
        open(1)
        open(3)
        open(4)
        XCTAssertEqual(decoded, [1, 2, 3, 4, 1, 4])
    }

    func testTheBackgroundOfAThumbnailIsDrawn() throws {
        let image = try XCTUnwrap(themeBackgroundImage(CGSize(width: 12, height: 8), scale: 2, palette: whitePalette, bubbled: true, background: .color(color: PlatformColor(0x456789).cgColor)))
        XCTAssertEqual([image.width, image.height], [24, 16])
        XCTAssertEqual(try color(image, 0.5, 0.5), 0xff456789)
    }

    func testAvailableFontFamiliesFollowTheSystemAndRenderer() {
        XCTAssertTrue(ThemeFontFamily.system.isAvailable)
        #if canImport(AppKit)
        XCTAssertTrue(ThemeFontFamily.monospaced.isAvailable)
        XCTAssertTrue(ThemeFontFamily.helveticaNeue.isAvailable)
        XCTAssertTrue(ThemeFontFamily.avenirNext.isAvailable)
        if #available(macOS 10.15, *) {
            XCTAssertTrue(ThemeFontFamily.rounded.isAvailable)
            XCTAssertTrue(ThemeFontFamily.serif.isAvailable)
        }
        #else
        final class StubFonts: LoomFontSource {
            let named: Set<String>
            init(_ named: Set<String>) { self.named = named }
            func metrics(of face: LoomFontFace, size: CGFloat) -> LoomFontMetrics? {
                named.contains(face.name) ? .system(size: size) : nil
            }
            func register(_ file: URL) {}
        }
        let savedSource = LoomFont.source
        let savedQuery = LoomStandardLibrary.environmentQueries["text.clusters"]
        defer {
            LoomFont.source = savedSource
            LoomStandardLibrary.environmentQueries["text.clusters"] = savedQuery
        }
        LoomFont.source = nil
        LoomStandardLibrary.environmentQueries["text.clusters"] = nil
        XCTAssertEqual(ThemeFontFamily.allCases.filter(\.isAvailable), [.system])
        LoomStandardLibrary.environmentQueries["text.clusters"] = { _, _ in .null }
        XCTAssertEqual(ThemeFontFamily.allCases.filter(\.isAvailable), [.system])
        var designs = ["rounded": ".SystemUIFont", "serif": "Georgia", "monospaced": "Consolas"]
        LoomStandardLibrary.environmentQueries["text.clusters"] = { args, _ in
            let design: String
            if args.count > 1, case let .record(record) = args[1] {
                design = record["design"]?.asString ?? ""
            } else {
                design = ""
            }
            return .list([.record(["font": .string(designs[design] ?? ".SystemUIFont")])])
        }
        XCTAssertEqual(ThemeFontFamily.allCases.filter(\.isAvailable), [.system, .serif, .monospaced])
        designs["rounded"] = "Rounded"
        XCTAssertTrue(ThemeFontFamily.rounded.isAvailable)
        LoomFont.source = StubFonts(["HelveticaNeue"])
        XCTAssertTrue(ThemeFontFamily.helveticaNeue.isAvailable)
        XCTAssertFalse(ThemeFontFamily.avenirNext.isAvailable)
        #endif
    }

    #if !os(macOS)
    func testOtherColorSpacesAreConvertedForDrawing() throws {
        let gray = PlatformColor(space: .named("kCGColorSpaceGenericGrayGamma2_2"), components: [0.5, 0.25]).cgColor
        XCTAssertEqual([gray.red, gray.green, gray.blue, gray.alpha], [0.5, 0.5, 0.5, 0.25])
        let wide = PlatformColor(space: .displayP3, components: [0.5, 0.4, 0.3, 1]), expected = wide.sRGB
        XCTAssertNotEqual(expected.redComponent, 0.5)
        let color = wide.cgColor
        XCTAssertEqual([color.red, color.green, color.blue, color.alpha], [expected.redComponent, expected.greenComponent, expected.blueComponent, 1])
    }

    func testTheAverageColorIsThatOfAllPixels() {
        var drawing = LoomPictureDrawing(size: CGSize(width: 4, height: 4), space: deviceColorSpace)
        drawing.fill(CGRect(x: 0, y: 0, width: 4, height: 2), PlatformColor(0xff0000).cgColor)
        drawing.fill(CGRect(x: 0, y: 2, width: 4, height: 2), PlatformColor(0x0000ff).cgColor)
        let color = averageColor(of: LoomImage(drawing.image()!, size: CGSize(width: 4, height: 4)))
        XCTAssertEqual(color.redComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(color.greenComponent, 0, accuracy: 0.02)
        XCTAssertEqual(color.blueComponent, 0.5, accuracy: 0.02)
    }
    #endif

    private func colors(_ image: LoomPixelImage?) throws -> (width: Int, height: Int, values: [UInt32]) {
        let image = try XCTUnwrap(image)
        var values: [UInt32] = []
        var drawing = LoomPictureDrawing(size: image.pixelSize, space: deviceColorSpace)
        drawing.draw(image, in: drawing.bounds, quality: .none, blend: .copy)
        _ = drawing.image { pixels, width, height, bytesPerRow in
            for row in 0 ..< height {
                for start in stride(from: row * bytesPerRow, to: row * bytesPerRow + width * 4, by: 4) {
                    values.append(UInt32(pixels[start + 3]) << 24 | UInt32(pixels[start + 2]) << 16 | UInt32(pixels[start + 1]) << 8 | UInt32(pixels[start]))
                }
            }
        }
        return (image.width, image.height, values)
    }

    private func color(_ image: LoomPixelImage?, _ x: CGFloat, _ y: CGFloat) throws -> UInt32 {
        let (width, height, values) = try colors(image)
        return values[Int(CGFloat(height) * y) * width + Int(CGFloat(width) * x)]
    }

    private func mainColor(_ image: LoomPixelImage) throws -> UInt32 {
        let pixel = try XCTUnwrap(colors(image).values.max { $0 >> 24 < $1 >> 24 }), alpha = pixel >> 24
        XCTAssertGreaterThan(alpha, 100, "The icon is empty")
        return [16, 8, 0].reduce(0xff) { $0 << 8 | min(255, ((pixel >> $1 & 255) * 255 + alpha / 2) / max(1, alpha)) }
    }
}
