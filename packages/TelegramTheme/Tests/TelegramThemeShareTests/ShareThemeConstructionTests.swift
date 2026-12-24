import XCTest
import SwiftSignalKit
import AppKit
import ColorPalette
import ThemeSettings
import InAppSettings
import Localization
import PlatformLoom
import PlatformMac
import PlatformServices
import TelegramIconsTheme
@testable import TelegramThemeShare
import Colors; import FoundationUtils
import LoomNavigation
import LoomCore
import LoomCompiler
import LoomUI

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
        let icons = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/TelegramTheme/Icons")
        let repo = icons.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let menuAnimations = ["Resources/tgs/menu", "Resources/tgs/menu/folders", "Resources/tgs"].map { repo.appendingPathComponent($0) }
        let missing = TelegramThemeImage.allCases.filter { image in
            catalog.image(forResource: NSImage.Name(image.rawValue)) == nil && !FileManager.default.fileExists(atPath: icons.appendingPathComponent("\(image.rawValue).svg").path)
                && !(image.rawValue.hasPrefix("menu_") && menuAnimations.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("\(image.rawValue).tgs").path) })
        }
        XCTAssertEqual(missing, [])
    }

    private static func pixel() -> CGImage {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    private static func vectorImage(_ name: String) -> LoomImage? {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/TelegramTheme/Icons/\(name).svg")
        guard let text = try? String(contentsOf: url, encoding: .utf8), let compiled = try? LoomSVG.compile(text) else {
            return nil
        }
        let scaling: LoomVectorTable.Scaling = text.contains("\(LoomVectorTable.scalingAttribute)=\"raster\"") ? .raster : .vector
        return LoomImage(vector: compiled.vector, scaling: scaling)
    }

    func testShareThemeBuildsFromTheVectorTableAlone() throws {
        var missing = Set<String>()
        var unloadable = Set<String>()
        registerThemeHooks(image: { image in
            guard let name = shareThemeAssets[image] else {
                missing.insert("\(image)")
                return LoomImage(ShareThemeConstructionTests.pixel(), size: NSMakeSize(1, 1))
            }
            guard shareThemeVectors.contains(name), let vector = ShareThemeConstructionTests.vectorImage(name), vector.cgImage != nil else {
                unloadable.insert(name)
                return LoomImage(ShareThemeConstructionTests.pixel(), size: NSMakeSize(1, 1))
            }
            return vector
        })
        for palette in [dayClassicPalette, whitePalette, darkPalette] {
            for bubbled in [false, true] {
                let built = generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper())
                for key in shareIconKeys {
                    _ = built.icons[key]
                }
            }
        }
        for image in shareEagerThemeImages {
            XCTAssertNotNil(shareThemeAssets[image], "\(image)")
        }
        XCTAssertFalse(shareIconKeys.isEmpty)
        XCTAssertEqual(missing.sorted(), [])
        XCTAssertEqual(unloadable.sorted(), [])

        let base = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
        XCTAssertTrue(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper()))
        XCTAssertFalse(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), contentFilter: .monochrome))
        XCTAssertFalse(base == generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), fontFamily: .serif))
        XCTAssertEqual(generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), fontFamily: .serif).fonts.id, ThemeFontFamily.serif.rawValue)
    }

    private func installThemeHooks(image: LoomImage = LoomImage(ShareThemeConstructionTests.pixel(), size: NSMakeSize(1, 1)), imageLoaded: @escaping (TelegramThemeImage) -> Void = { _ in }, liteMode: @escaping () -> LiteMode) {
        registerThemeHooks(image: { name in
            imageLoaded(name)
            return image
        }, liteMode: liteMode)
    }

    private func registerThemeHooks(image: @escaping (TelegramThemeImage) -> LoomImage, liteMode: @escaping () -> LiteMode = { .standart }) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: image, icons: generateIcons(from:bubbled:),
            setDefaultTheme: { _ in }, liteMode: liteMode, darkAppearance: { theme }))
    }

    private func makeDarkTestTheme() -> TelegramPresentationTheme {
        installThemeHooks { .standart }
        return generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
    }

    private func drainMainQueue(_ description: String) {
        let drained = expectation(description: description)
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testThemeRecordsKeepPaletteBadgeColorsAndOriginalSnapshot() {
        installThemeHooks(liteMode: { .standart })
        for palette in [dayClassicPalette, darkPalette, monochromePalette, monochromeDarkPalette] {
            let presentation = updateTheme(with: ThemePaletteSettings.defaultTheme.withUpdatedPalette(palette))
            XCTAssertTrue(presentation.colors === palette)
            XCTAssertTrue(presentation.withUpdatedFontSize(17).chatList === presentation.chatList)
            XCTAssertTrue(presentation.withUpdatedFontSize(17).tabBar === presentation.tabBar)
        }
    }

    func testLazyBackIconKeepsTheThemeScaleAcrossDisplayChanges() throws {
        let previous = System.backingScale
        defer { System.updateScaleFactor(previous); installThemeHooks { .standart } }
        let back = try XCTUnwrap(Self.vectorImage("Icon_ChatNavigationBack"))
        let menu = try XCTUnwrap(Self.vectorImage("Icon_ChatActionsActive"))
        registerThemeHooks(image: { $0 == .iconChatNavigationBack ? back : menu })
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            let original = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
            let actions = original.icons[.chatActions]
            let next: CGFloat = scale == 1 ? 2 : 1
            System.updateScaleFactor(next)
            let arrow = original.icons[.chatNavigationBack]
            XCTAssertEqual(arrow.width, Int(8 * scale))
            XCTAssertEqual(arrow.height, Int(14 * scale))
            XCTAssertEqual(original.icons[.settingsSecurity].width, Int(24 * scale))
            XCTAssertEqual(original.icons[.settingsSecurityActive].width, Int(24 * scale))
            XCTAssertIdentical(original.icons[.chatActions], actions)
            let refreshed = original.new()
            XCTAssertEqual(refreshed.icons[.chatNavigationBack].height, Int(14 * next))
            XCTAssertEqual(refreshed.icons[.chatActions].width, Int(30 * next))
            XCTAssertIdentical(original.icons[.chatNavigationBack], arrow)
        }
    }

    func testNativeIconVariantsKeepTheirAssetLoadsAndSize() {
        let sourceSize = CGSize(width: 20, height: 20)
        let sourceImage = LoomRaster.image(in: sourceSize.bounds, scale: 1, flipped: false, space: deviceColorSpace, draw: { [size = sourceSize] context in
            context.clear(size.bounds)
            context.setFillColor(PlatformColor.white.cgColor)
            context.fill(CGRect(x: 1, y: 2, width: 5, height: 8))
        })!
        let source = LoomImage(sourceImage, size: sourceSize)
        var requested: [TelegramThemeImage] = []
        installThemeHooks(image: source, imageLoaded: { requested.append($0) }, liteMode: { .standart })
        defer { installThemeHooks { .standart } }

        func pixels(_ points: CGFloat) -> Int { Int(points * System.backingScale) }
        let secretWidth = source.precomposed(PlatformColor.black.cgColor, flipVertical: true).width
        let variants: [(TelegramIconsTheme.Key, [TelegramThemeImage], Int)] = [
            (.verifyDialog, [.iconVerifyDialog], pixels(16)),
            (.verifyDialogActive, [.iconVerifyDialog], pixels(16)),
            (.verify_dialog_left, [.iconVerifiedTelegram], pixels(16)),
            (.verify_dialog_active_left, [.iconVerifiedTelegram], pixels(16)),
            (.chatMention, [.iconChatMention], pixels(38)),
            (.chat_failed_scroller_active, [.iconDialogSendingError], pixels(38)),
            (.ivAudioPlay, [.iconChatMusicPlay], pixels(40)),
            (.ivAudioPause, [.iconChatMusicPause], pixels(40)),
            (.chatSecretThumb, [.iconSecretAutoremoveMedia], secretWidth),
            (.chatSecretThumbSmall, [.iconSecretAutoremoveMedia], Int(Double(secretWidth) * 0.7)),
            (.avatar_star_badge_active, [.iconStarCurrency, .iconStarOutline], source.precomposed().width),
            (.avatar_star_badge_large_gray, [.iconStarCurrencyBigSize, .iconStarOutlineBigSize], source.precomposed().width),
        ]
        for palette in [dayClassicPalette, darkPalette, monochromePalette] {
            let icons = generateIcons(from: palette, bubbled: true)
            for (key, assets, size) in variants {
                requested.removeAll()
                let icon = icons[key]
                XCTAssertEqual(requested, assets)
                XCTAssertEqual(icon.width, size)
                XCTAssertEqual(icon.height, icon.width)
                XCTAssertIdentical(icons[key], icon)
                XCTAssertEqual(requested, assets)
            }
        }
    }

    func testServiceIconsResolveOnFirstAccessAndStayWithTheirTheme() {
        var requested: [TelegramThemeImage] = []
        installThemeHooks(imageLoaded: { requested.append($0) }, liteMode: { .standart })
        defer { installThemeHooks { .standart } }
        let theme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        requested.removeAll()
        let variants: [(KeyPath<TelegramPresentationTheme, CGImage>, TelegramThemeImage)] = [
            (\.chatReadMarkServiceOverlayBubble1, .iconMessageCheckMark1),
            (\.chatReadMarkServiceOverlayBubble2, .iconMessageCheckmark2),
            (\.chatChannelViewsOverlayServiceBubble, .iconChannelViews),
            (\.chatDiceStakeOverlayServiceBubble, .iconTonCurrency),
            (\.chat_comments_overlay, .iconChannelCommentsOverlay),
        ]
        for (path, asset) in variants {
            let icon = theme[keyPath: path]
            XCTAssertEqual(requested, [asset])
            XCTAssertIdentical(theme[keyPath: path], icon)
            XCTAssertEqual(requested, [asset])
            requested.removeAll()
        }
    }

    func testArtworkKeepsItsVariantsAndLazyAssetLoads() {
        var requested: [TelegramThemeImage] = []
        installThemeHooks(imageLoaded: { requested.append($0) }, liteMode: { .standart })
        defer { installThemeHooks { .standart } }
        let icons = generateIcons(from: dayClassicPalette, bubbled: true)
        let cases: [(TelegramIconsTheme.Key, [TelegramThemeImage], CGSize)] = [
            (.locationPin, [.iconLocationPin], CGSize(width: 40, height: 40)),
            (.locationMapPin, [.iconLocationPin], CGSize(width: 40, height: 46)),
            (.settingsSecurity, [.iconSettingsSecurity], CGSize(width: 24, height: 24)),
            (.settingsSecurityActive, [.iconSettingsSecurity], CGSize(width: 24, height: 24)),
            (.chatActionsActive, [.iconChatActionsActive], CGSize(width: 36, height: 36)),
            (.chatScrollDown, [], CGSize(width: 38, height: 38)),
            (.chatScrollUp, [], CGSize(width: 38, height: 38)),
            (.premium_account, [.iconPremiumStickerPack], CGSize(width: 24, height: 24)),
            (.poll_selected, [.iconPollSelected], CGSize(width: 19, height: 19)),
            (.login_qr_empty_cap, [], CGSize(width: 60, height: 60)),
        ]
        for (key, assets, size) in cases {
            requested.removeAll()
            let image = icons[key]
            XCTAssertIdentical(icons[key], image)
            XCTAssertEqual(requested, assets)
            XCTAssertEqual(image.width, Int(size.width * System.backingScale))
            XCTAssertEqual(image.height, Int(size.height * System.backingScale))
        }
        XCTAssertNotEqual(icons[.chatScrollUp].dataProvider?.data as Data?, icons[.chatScrollDown].dataProvider?.data as Data?)
    }

    func testServiceTintAndTextFollowTheVisibleMode() {
        final class BackgroundFixture: TelegramPresentationTheme {
            var mode: TableBackgroundMode = .plain
            override var backgroundMode: TableBackgroundMode { mode }
        }

        installThemeHooks { .standart }
        let palette = darkPalette
        let image = LoomImage(Self.pixel(), size: NSMakeSize(1, 1))
        let template = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let visible: [(Wallpaper, Bool)] = [(.none, false), (.color(0x112233), false), (.builtin, true), (.emoticon("🎨"), true)]
        for (wallpaper, expectsWallpaper) in visible {
            let themed = template.withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: nil))
            XCTAssertEqual(themed.hasWallpaper, expectsWallpaper)
            XCTAssertFalse(themed.withUpdatedChatMode(false).hasWallpaper)
            XCTAssertFalse(themed.shouldBlurService)
        }
        let solid = PlatformColor(hue: 0.2, saturation: 0.5, brightness: 0.8, alpha: 1)
        let tint = getAverageColor(solid)
        XCTAssertEqual(tint.alphaComponent, 0.5)
        XCTAssertEqual(tint.hsb.saturation, 0.65, accuracy: 0.002)
        XCTAssertEqual(tint.hsb.brightness, 0.52, accuracy: 0.002)

        let colors = [PlatformColor(0xff0000), PlatformColor(0x0000ff)]
        let gradient = getAverageColor(colors[0].blended(withFraction: 0.5, of: colors[1]))
        let pattern = getAverageColor(PlatformColor.average(of: colors).withAlphaComponent(0.6))
        let cases: [(TableBackgroundMode, Bool, PlatformColor, PlatformColor)] = [
            (.plain, true, palette.chatBackground, palette.grayText),
            (.color(color: palette.background.cgColor), true, palette.background, palette.grayText),
            (.color(color: solid.cgColor), true, solid, solid.brightnessAdjustedColor),
            (.color(color: solid.cgColor), false, palette.chatBackground, palette.grayText),
            (.gradient(colors: colors.map(\.cgColor), rotation: nil), true, gradient, gradient.brightnessAdjustedColor),
            (.tiled(image: image), true, getAverageColor(image), getAverageColor(image).brightnessAdjustedColor),
            (.background(image: image, intensity: nil, colors: colors.map(\.cgColor), rotation: nil), true,
             .average(of: [getAverageColor(image), pattern]), PlatformColor(rgb: 0xffffff)),
        ]
        for (mode, bubbled, fill, text) in cases {
            let fixture = BackgroundFixture(colors: palette, cloudTheme: nil, search: template.search, chatList: template.chatList,
                                            tabBar: template.tabBar, icons: template.icons, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper())
            fixture.mode = mode
            XCTAssertEqual(fixture.chatServiceItemColor, fill)
            XCTAssertEqual(fixture.chatServiceItemTextColor, text)
            fixture.mode = .plain
            XCTAssertEqual(fixture.chatServiceItemColor, fill)
            XCTAssertEqual(fixture.chatServiceItemTextColor, text)
        }
    }

    func testPreparingColorsAndWallpaperBuildsOneInputTheme() {
        var quotes = 0
        installThemeHooks(imageLoaded: { if $0 == .iconQuote { quotes += 1 } }, liteMode: { .standart })
        defer { installThemeHooks { .standart } }
        let red = ThemeWallpaper(wallpaper: .color(0xff0000), associated: nil)
        let green = ThemeWallpaper(wallpaper: .color(0x00ff00), associated: nil)
        let original = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: true, fontSize: 17, wallpaper: red, backgroundSize: NSSize(width: 372, height: 460), liquidGlass: false, scaleFactor: 1.5)
        let base = original.withUpdatedEmoticonThemes([(.emoticon("🎨"), original)])
        _ = base.backgroundMode
        for palette in [darkPalette, whitePalette] {
            for wallpaper in [red, green, ThemeWallpaper(wallpaper: .emoticon("🎨"), associated: nil)] {
                let reference = base.withUpdatedColors(palette).withUpdatedWallpaper(wallpaper)
                quotes = 0
                let result = base.withUpdatedColors(palette, wallpaper: wallpaper)
                XCTAssertEqual(quotes, 1)
                XCTAssertEqual(result, reference)
                XCTAssertEqual(result.backgroundMode, reference.backgroundMode)
                XCTAssertIdentical(result.emoticonThemes.first?.1, original)
            }
        }
        XCTAssertEqual(base.wallpaper, red)
        XCTAssertIdentical(base.colors, darkPalette)
    }

    func testBuiltinWallpaperCacheDoesNotKeepUnusedImagesAlive() {
        let size = NSSize(width: 237, height: 491)
        let colors: [PlatformColor] = [PlatformColor(0xff0000), PlatformColor(0x0000ff)]
        weak var released: AnyObject?
        autoreleasepool {
            let image = LoomImage(Self.pixel(), size: NSMakeSize(1, 1))
            released = image.identity
            let background = TableBackgroundMode.background(image: image, intensity: nil, colors: colors.map(\.cgColor), rotation: nil)
            cacheBackground(.builtin, palette: darkPalette, size: size, background: background, scaleFactor: 2)
            XCTAssertNil(cachedBackground(.builtin, palette: whitePalette, size: size, scaleFactor: 2))
            XCTAssertNil(cachedBackground(.builtin, palette: darkPalette, size: size, scaleFactor: 1))
            guard case let .background(cached, _, cachedColors, _)? = cachedBackground(.builtin, palette: darkPalette, size: NSSize(width: 982, height: 100), scaleFactor: 1) else {
                return XCTFail("Missing wallpaper while in use")
            }
            XCTAssertEqual(cached, image)
            XCTAssertEqual(cachedColors, colors.map(\.cgColor))
        }
        XCTAssertNil(released)
        XCTAssertNil(cachedBackground(.builtin, palette: darkPalette, size: size, scaleFactor: 2))
    }

    func testReplacingBuiltinWallpaperDoesNotAffectOtherBackgrounds() {
        let size = NSSize(width: 350, height: 723)
        let mode = TableBackgroundMode.background(image: LoomImage(Self.pixel(), size: NSMakeSize(1, 1)), intensity: nil, colors: nil, rotation: nil)
        cacheBackground(.none, palette: darkPalette, size: size, background: mode)
        cacheBackground(.builtin, palette: darkPalette, size: size, background: mode)
        cacheBackground(.builtin, palette: darkPalette, size: size, background: .color(color: NSColor.blue.cgColor))
        XCTAssertEqual(cachedBackground(.builtin, palette: darkPalette, size: size), .color(color: NSColor.blue.cgColor))
        XCTAssertEqual(cachedBackground(.none, palette: darkPalette, size: size), mode)
        cacheBackground(.builtin, palette: darkPalette, size: size, background: mode)
        XCTAssertEqual(cachedBackground(.builtin, palette: darkPalette, size: size), mode)
    }

    func testLocaleBelongsToTheAppearanceSnapshot() {
        installThemeHooks { .standart }
        let previous = presentation
        defer { updateTheme(previous) }
        let built = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper())
        updateTheme(built)
        let primary = Language(languageCode: "fr-CA", customPluralizationCode: nil, strings: [:])
        let fallback = Language(languageCode: "pt-BR", customPluralizationCode: nil, strings: [:])
        for base in [nil, fallback] {
            let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: base, localizedName: "Test")
            let snapshot = Appearance(language: language, presentation: built)
            XCTAssertEqual(snapshot.locale, Locale(identifier: (base ?? primary).languageCode))
        }
        XCTAssertEqual(appAppearance.locale, Locale(identifier: appCurrentLanguage.languageCode))
    }

    func testAppearanceReplaysAndDeliversIndependentSnapshotsUntilDisposal() {
        let small = makeDarkTestTheme()
        let large = small.withUpdatedFontSize(16)
        let previous = appCurrentLanguage
        func useLanguage(_ code: String, name: String) {
            applyUILocalization(.init(primaryComponent: .init(languageCode: code, localizedName: name, localization: .init(version: 1, entries: []), customPluralizationCode: nil), secondaryComponent: nil))
        }
        defer { useLanguage(previous.languageCode, name: previous.localizedName) }
        _themeSignal.set(small)
        useLanguage("fr", name: "French")
        var values: [Appearance] = []
        let signal = appearanceSignal
        let first = signal.start(next: { value in
            XCTAssertTrue(Thread.isMainThread)
            values.append(value)
        })
        defer { first.dispose() }
        XCTAssertEqual(values.map(\.languageCode), ["fr"])
        values.first?.presentation = large
        var sizes: [CGFloat] = []
        let other = signal.start(next: { sizes.append($0.presentation.fontSize) })
        XCTAssertEqual(sizes, [13])
        useLanguage("es", name: "Spanish")
        _themeSignal.set(large)
        _themeSignal.set(small)
        first.dispose()
        _themeSignal.set(large)
        other.dispose()
        _themeSignal.set(small)
        XCTAssertEqual(values.map(\.languageCode), ["fr", "es", "es", "es"])
        XCTAssertEqual(values.map { $0.presentation.fontSize }, [16, 13, 16, 13])
        XCTAssertEqual(sizes, [13, 13, 16, 13, 16])
    }

    func testNestedThemeChangeDoesNotRestoreTheSupersededAppearance() {
        let small = makeDarkTestTheme()
        let medium = small.withUpdatedFontSize(15)
        let large = small.withUpdatedFontSize(17)
        _themeSignal.set(small)
        var firstSizes: [CGFloat] = []
        let first = appearanceSignal.start(next: { value in
            firstSizes.append(value.presentation.fontSize)
            if value.presentation === medium {
                _themeSignal.set(large)
            }
        })
        defer { first.dispose() }
        var secondSizes: [CGFloat] = []
        let second = appearanceSignal.start(next: { secondSizes.append($0.presentation.fontSize) })
        defer { second.dispose() }
        _themeSignal.set(medium)
        XCTAssertEqual(firstSizes, [13, 15, 17])
        XCTAssertEqual(secondSizes, [13, 17])
        var replay: TelegramPresentationTheme?
        appearanceSignal.start(next: { replay = $0.presentation }).dispose()
        XCTAssertTrue(replay === large)
    }

    func testBackgroundAppearanceSubscriptionReplaysOnMain() {
        let built = makeDarkTestTheme()
        _themeSignal.set(built)
        let replay = expectation(description: "Current appearance")
        let disposed = expectation(description: "Disposed")
        DispatchQueue.global().async {
            let subscription = appearanceSignal.start(next: { value in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(value.language === appCurrentLanguage)
                XCTAssertEqual(value.presentation.fontSize, 13)
                replay.fulfill()
            })
            DispatchQueue.main.async {
                subscription.dispose()
                disposed.fulfill()
            }
        }
        wait(for: [replay, disposed], timeout: 5, enforceOrder: true)
    }

    func testBackgroundReplayUsesThemeAtMainThreadDelivery() {
        let small = makeDarkTestTheme()
        let large = small.withUpdatedFontSize(17)
        _themeSignal.set(small)
        let started = DispatchSemaphore(value: 0)
        let replay = expectation(description: "Current theme")
        let disposed = expectation(description: "Disposed after replay")
        DispatchQueue.global().async {
            let subscription = appearanceSignal.start(next: { value in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(value.presentation === large)
                replay.fulfill()
            })
            DispatchQueue.main.async {
                subscription.dispose()
                disposed.fulfill()
            }
            started.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        _themeSignal.set(large)
        wait(for: [replay, disposed], timeout: 5, enforceOrder: true)
    }

    func testAppearanceReadsCalendarOnlyWhileObserved() {
        _themeSignal.set(makeDarkTestTheme())
        let center = NotificationCenter()
        var reads = 0
        var day: Int32 = 1
        let source = AppearanceObservers(notificationCenter: center, currentDay: {
            reads += 1
            return day
        })
        let signal = Signal(source.subscribe)
        XCTAssertNil(source.timer)
        var updates = 0
        let first = signal.start(next: { _ in updates += 1 })
        weak var timer: SwiftSignalKit.Timer?
        timer = source.timer
        XCTAssertNotNil(timer)
        let second = signal.start(next: { _ in updates += 1 })
        XCTAssertEqual(updates, 2)
        let previous = reads
        center.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(reads, previous + 1)
        XCTAssertEqual(updates, 2)
        first.dispose()
        day = 2
        center.post(name: .NSCalendarDayChanged, object: nil)
        XCTAssertEqual(updates, 3)
        second.dispose()
        let idle = reads
        day = 3
        center.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(reads, idle)
        let third = signal.start(next: { _ in updates += 1 })
        drainMainQueue("Calendar retained for the new reader")
        XCTAssertNotNil(timer)
        XCTAssertTrue(source.timer === timer)
        center.post(name: .NSCalendarDayChanged, object: nil)
        XCTAssertEqual(updates, 4)
        day = 4
        center.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(updates, 5)
        third.dispose()
        drainMainQueue("Calendar observers released")
        XCTAssertNil(timer)
        XCTAssertNil(source.timer)
        let fourth = signal.start(next: { _ in updates += 1 })
        defer { fourth.dispose() }
        day = 5
        center.post(name: .NSCalendarDayChanged, object: nil)
        XCTAssertEqual(updates, 7)
    }

    func testPendingDayChangeDoesNotReplayToANewAppearanceReader() {
        _themeSignal.set(makeDarkTestTheme())
        let center = NotificationCenter()
        let day = Atomic<Int32>(value: 1)
        let source = AppearanceObservers(notificationCenter: center, currentDay: { day.with { $0 } })
        let signal = Signal(source.subscribe)
        let first = signal.start(next: { _ in })
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = day.swap(2)
            center.post(name: .NSCalendarDayChanged, object: nil)
            posted.signal()
        }
        XCTAssertEqual(posted.wait(timeout: .now() + 5), .success)
        first.dispose()
        var updates = 0
        let second = signal.start(next: { _ in updates += 1 })
        defer { second.dispose() }
        drainMainQueue("Pending day change delivered")
        XCTAssertEqual(updates, 1)
    }

    func testAnInterfaceDirectionChangePublishesADifferentAppearance() {
        _themeSignal.set(makeDarkTestTheme())
        let center = NotificationCenter()
        let source = AppearanceObservers(notificationCenter: center, currentDay: { 1 })
        let signal = Signal(source.subscribe)
        var values: [Appearance] = []
        let subscription = signal.start(next: { values.append($0) })
        defer {
            subscription.dispose()
            LoomNavigationStage.rightToLeft = false
        }
        XCTAssertEqual(values.count, 1)
        XCTAssertFalse(values[0].rightToLeft)
        LoomNavigationStage.rightToLeft = true
        center.post(name: LoomNavigationStage.directionDidChange, object: nil)
        drainMainQueue("Direction change published")
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(values[1].rightToLeft)
        XCTAssertFalse(values[0].isValueEqual(to: values[1]), "rows built for the old direction are rebuilt")
        XCTAssertTrue(values[1].isValueEqual(to: Appearance(language: values[1].language, presentation: values[1].presentation, rightToLeft: true)))
        subscription.dispose()
        LoomNavigationStage.rightToLeft = false
        center.post(name: LoomNavigationStage.directionDidChange, object: nil)
        drainMainQueue("Released observers stay quiet")
        XCTAssertEqual(values.count, 2)
    }

    func testAppearanceObserverLifetimesAndAllocationBudget() {
        _themeSignal.set(makeDarkTestTheme())
        appearanceSignal.start(next: { _ in }).dispose()
        weak var released: NSObject?
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        let count = 128
        autoreleasepool {
            let token = NSObject()
            released = token
            malloc_zone_statistics(nil, &before)
            let observers = (0..<count).map { _ in
                appearanceSignal.start(next: { _ in _ = token.hash })
            }
            malloc_zone_statistics(nil, &after)
            for observer in observers { observer.dispose() }
        }
        XCTAssertNil(released)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 15 * count)
    }

    func testThemeSignalPublishesChangesToTheSelectedWallpaperUnderTheSameID() {
        installThemeHooks { .standart }
        let base = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper())
        let selected = base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .emoticon("🎨"), associated: nil))
        let red = base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0xff0000), associated: nil))
        let green = base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0x00ff00), associated: nil))
        let initial = selected.withUpdatedEmoticonThemes([(.emoticon("🌙"), green), (.emoticon("🎨"), red)])
        let updated = selected.withUpdatedEmoticonThemes([(.emoticon("🌙"), red), (.emoticon("🎨"), green)])
        _themeSignal.set(initial)
        var received: [TelegramPresentationTheme] = []
        let observer = themeSignal.start(next: { received.append($0) })
        defer { observer.dispose() }
        _themeSignal.set(selected.withUpdatedEmoticonThemes([(.emoticon("🌙"), red), (.emoticon("🎨"), red)]))
        XCTAssertEqual(received.count, 1)
        _themeSignal.set(updated)
        _themeSignal.set(updated.withUpdatedEmoticonThemes([(.emoticon("🌙"), red), (.emoticon("🎨"), green.withUpdatedFontSize(17))]))
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.last === updated)
        let nested = base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .emoticon("☀️"), associated: nil))
        XCTAssertFalse(nested.withUpdatedEmoticonThemes([(.emoticon("☀"), initial)]) == nested.withUpdatedEmoticonThemes([(.emoticon("☀"), updated)]))
    }

    func testNestedThemeChangeKeepsDirectAndAppearanceReadersOnTheLatestSize() {
        let small = makeDarkTestTheme()
        let medium = small.withUpdatedFontSize(15)
        let large = small.withUpdatedFontSize(17)
        _themeSignal.set(small)
        let first = themeSignal.start(next: { value in
            if value === medium {
                _themeSignal.set(large)
            }
        })
        defer { first.dispose() }
        var direct: [CGFloat] = []
        var combined: [CGFloat] = []
        let second = themeSignal.start(next: { direct.append($0.fontSize) })
        defer { second.dispose() }
        let third = appearanceSignal.start(next: { combined.append($0.presentation.fontSize) })
        defer { third.dispose() }
        _themeSignal.set(medium)
        XCTAssertEqual(direct, [13, 17])
        XCTAssertEqual(combined, direct)
        var replay: TelegramPresentationTheme?
        appearanceSignal.start(next: { replay = $0.presentation }).dispose()
        XCTAssertTrue(replay === large)
    }

    func testDelayedThemeReplayCannotUndoAMainThreadChange() {
        let small = makeDarkTestTheme()
        let large = small.withUpdatedFontSize(17)
        _themeSignal.set(small)
        let started = DispatchSemaphore(value: 0)
        let drained = expectation(description: "Queued replay drained")
        var sizes: [CGFloat] = []
        let receive: (TelegramPresentationTheme) -> Void = { value in
            XCTAssertTrue(Thread.isMainThread)
            sizes.append(value.fontSize)
        }
        DispatchQueue.global().async {
            let subscription = themeSignal.start(next: receive)
            DispatchQueue.main.async {
                subscription.dispose()
                drained.fulfill()
            }
            started.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        _themeSignal.set(large)
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(sizes, [17])
    }

    func testQueuedThemeChangesRespectDisposalAndReplay() {
        let small = makeDarkTestTheme()
        let medium = small.withUpdatedFontSize(15)
        let large = small.withUpdatedFontSize(17)
        _themeSignal.set(small)
        var direct: [CGFloat] = []
        let active = themeSignal.start(next: { value in
            XCTAssertTrue(Thread.isMainThread)
            direct.append(value.fontSize)
        })
        defer { active.dispose() }
        var removed: [CGFloat] = []
        let early = themeSignal.start(next: { removed.append($0.fontSize) })
        let queued = DispatchSemaphore(value: 0)
        let drained = expectation(description: "Queued changes drained")
        DispatchQueue.global().async {
            _themeSignal.set(medium)
            _themeSignal.set(large)
            DispatchQueue.main.async { drained.fulfill() }
            queued.signal()
        }
        XCTAssertEqual(queued.wait(timeout: .now() + 5), .success)
        early.dispose()
        var late: [CGFloat] = []
        let new = themeSignal.start(next: { late.append($0.fontSize) })
        defer { new.dispose() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(direct, [13, 15, 17])
        XCTAssertEqual(removed, [13])
        XCTAssertEqual(late, [17])
    }

    func testThemeReadersShareMainQueueDelivery() {
        _themeSignal.set(makeDarkTestTheme())
        let signal = themeSignal
        signal.start(next: { _ in }).dispose()
        let count = 128
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        let readers = (0..<count).map { _ in signal.start(next: { _ in }) }
        malloc_zone_statistics(nil, &after)
        readers.forEach { $0.dispose() }
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), count * 6)
    }

    func testThemeObserversReplayAndReleaseIndependently() {
        let small = makeDarkTestTheme()
        let large = small.withUpdatedFontSize(16)
        let signal = themeSignal
        _themeSignal.set(small)
        var sizes: [CGFloat] = []
        let first = signal.start(next: { value in
            XCTAssertTrue(Thread.isMainThread)
            sizes.append(value.fontSize)
        })
        XCTAssertEqual(sizes, [13])
        _themeSignal.set(small.withUpdatedFontSize(13))
        _themeSignal.set(large)
        XCTAssertEqual(sizes, [13, 16])

        weak var released: NSObject?
        for _ in 0..<100 {
            autoreleasepool {
                let token = NSObject()
                released = token
                var replayed = 0
                let next = signal.start(next: { value in
                    XCTAssertTrue(value === large)
                    XCTAssertTrue(token === released)
                    replayed += 1
                })
                XCTAssertEqual(replayed, 1)
                next.dispose()
            }
            XCTAssertNil(released)
        }
        _themeSignal.set(small)
        first.dispose()
        _themeSignal.set(large)
        XCTAssertEqual(sizes, [13, 16, 13])
    }

    func testFontChangesPreserveTheSnapshotAndRefreshUsesEffectiveGlass() {
        let previous = System.liquidGlass
        defer { System.liquidGlass = previous }
        var mode = LiteMode.standart
        installThemeHooks { mode }

        let original = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false, scaleFactor: 1.5)
        mode.enabled = true
        System.liquidGlass = false
        let resized = original.withUpdatedFontSize(16)
        XCTAssertEqual(resized.fontSize, 16)
        XCTAssertEqual(resized.scaleFactor, original.scaleFactor)
        XCTAssertEqual(resized.liteMode, original.liteMode)
        XCTAssertFalse(resized.liquidGlass)

        let refreshed = original.new()
        XCTAssertEqual(refreshed.liteMode, mode)
        XCTAssertEqual(refreshed.scaleFactor, System.backingScale)
        XCTAssertFalse(refreshed.liquidGlass)
        mode.enabled = false
        System.liquidGlass = true
        XCTAssertEqual(refreshed.new().liquidGlass, System.liquidGlassAvailable)
        XCTAssertFalse(refreshed.withUpdatedFontSize(14).liquidGlass)
    }

    func testCurrencyAssetsFollowTheContentFilterAndGlyphsDoNot() throws {
        let red: LoomImage = {
            let image = NSImage(size: NSMakeSize(4, 4))
            image.lockFocus()
            PlatformColor(red: 1, green: 0, blue: 0, alpha: 1).nsColor.setFill()
            NSRect(x: 0, y: 0, width: 4, height: 4).fill()
            image.unlockFocus()
            return LoomImage(image)
        }()
        registerThemeHooks(image: { _ in red })
        let original = presentation
        defer { updateTheme(original) }
        updateTheme(PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .none, fonts: original.fonts))
        XCTAssertEqual(TelegramThemeHooks.shared.image(.iconStarCurrency), red)
        updateTheme(PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .monochrome, fonts: original.fonts))
        XCTAssertEqual(TelegramThemeHooks.shared.image(.iconChatAttach), red)
        let star = TelegramThemeHooks.shared.image(.iconStarCurrency)
        XCTAssertNotEqual(star, red)
        XCTAssertEqual(TelegramThemeHooks.shared.image(.iconStarCurrency), star)
        let cg = try XCTUnwrap(star.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: cg)
        let color = try XCTUnwrap(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.redComponent, color.greenComponent, accuracy: 0.02)
        XCTAssertEqual(color.greenComponent, color.blueComponent, accuracy: 0.02)
        XCTAssertGreaterThan(color.redComponent, 0.2)
        XCTAssertLessThan(color.redComponent, 0.5)
    }
}
