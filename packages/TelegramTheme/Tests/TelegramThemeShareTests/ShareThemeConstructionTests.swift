import XCTest
import AppKit
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramIconsTheme
import TelegramThemeShare
import TGUIKit

final class ShareThemeConstructionTests: XCTestCase {
    private static func compiledCatalog(for target: String) throws -> Bundle {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let catalog = repo.appendingPathComponent(target).appendingPathComponent("Assets.xcassets")
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("\(target)-Catalog-\(UUID().uuidString).bundle")
        let resources = bundle.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": "org.telegram.share-catalog-test", "CFBundlePackageType": "BNDL"]
        info.write(to: bundle.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["actool", catalog.path, "--compile", resources.path, "--platform", "macosx", "--minimum-deployment-target", "10.13", "--target-device", "mac", "--output-partial-info-plist", bundle.appendingPathComponent("partial.plist").path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: resources.appendingPathComponent("Assets.car").path))
        return try XCTUnwrap(Bundle(url: bundle))
    }

    func testAppThemeImageNamesResolveInTheAppCatalog() throws {
        let catalog = try Self.compiledCatalog(for: "Telegram-Mac")
        defer { try? FileManager.default.removeItem(at: catalog.bundleURL) }
        let missing = TelegramThemeImage.allCases.filter { image in
            catalog.image(forResource: NSImage.Name(image.rawValue)) == nil
        }
        XCTAssertEqual(missing, [])
    }

    private static func pixel() -> CGImage {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    func testShareThemeBuildsFromTheShareCatalogAlone() throws {
        let catalog = try Self.compiledCatalog(for: "TelegramShare")
        var missing = Set<String>()
        var unloadable = Set<String>()
        TelegramThemeHooks.install(TelegramThemeHooks(image: { image in
            guard let name = shareThemeAssets[image] else {
                missing.insert("\(image)")
                return NSImage(cgImage: ShareThemeConstructionTests.pixel(), size: NSMakeSize(1, 1))
            }
            guard let loaded = catalog.image(forResource: name), loaded.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil else {
                unloadable.insert(name)
                return NSImage(cgImage: ShareThemeConstructionTests.pixel(), size: NSMakeSize(1, 1))
            }
            return loaded
        }, icons: { palette, bubbled in
            return generateIcons(from: palette, bubbled: bubbled)
        }, chatGroupToggleSelected: { _, _ in
            return ShareThemeConstructionTests.pixel()
        }, chatGroupToggleUnselected: { _, _ in
            return ShareThemeConstructionTests.pixel()
        }, setDefaultTheme: { _ in
        }, liteMode: {
            return .standart
        }, darkAppearance: {
            return theme
        }, liveStreamBadgeColor: {
            return .red
        }))
        for palette in [dayClassicPalette, whitePalette, darkPalette] {
            for bubbled in [false, true] {
                let built = generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper())
                for (_, path) in shareIconAccessors {
                    _ = built.icons[keyPath: path]
                }
            }
        }
        for image in shareEagerThemeImages {
            XCTAssertNotNil(shareThemeAssets[image], "\(image)")
        }
        XCTAssertFalse(shareIconAccessors.isEmpty)
        XCTAssertEqual(missing.sorted(), [])
        XCTAssertEqual(unloadable.sorted(), [])

        let base = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
        XCTAssertTrue(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()))
        XCTAssertFalse(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), contentFilter: .monochrome))
        XCTAssertFalse(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), fontFamily: .serif))
        XCTAssertEqual(generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), fontFamily: .serif).fonts.family, .serif)
    }

    func testCurrencyAssetsFollowTheContentFilterAndGlyphsDoNot() throws {
        let red: NSImage = {
            let image = NSImage(size: NSMakeSize(4, 4))
            image.lockFocus()
            NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 4, height: 4).fill()
            image.unlockFocus()
            return image
        }()
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in red }, icons: { palette, bubbled in
            return generateIcons(from: palette, bubbled: bubbled)
        }, chatGroupToggleSelected: { _, _ in ShareThemeConstructionTests.pixel() }, chatGroupToggleUnselected: { _, _ in ShareThemeConstructionTests.pixel() }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }, liveStreamBadgeColor: { .red }))
        let original = presentation
        defer { updateTheme(original) }
        updateTheme(PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .none, fonts: original.fonts))
        XCTAssertTrue(TelegramThemeHooks.shared.image(.iconStarCurrency) === red)
        updateTheme(PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .monochrome, fonts: original.fonts))
        XCTAssertTrue(TelegramThemeHooks.shared.image(.iconChatAttach) === red)
        let star = TelegramThemeHooks.shared.image(.iconStarCurrency)
        XCTAssertFalse(star === red)
        XCTAssertTrue(TelegramThemeHooks.shared.image(.iconStarCurrency) === star)
        var rect = CGRect(x: 0, y: 0, width: 4, height: 4)
        let cg = try XCTUnwrap(star.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cg)
        let color = try XCTUnwrap(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.redComponent, color.greenComponent, accuracy: 0.02)
        XCTAssertEqual(color.greenComponent, color.blueComponent, accuracy: 0.02)
        XCTAssertGreaterThan(color.redComponent, 0.2)
        XCTAssertLessThan(color.redComponent, 0.5)
    }
}
