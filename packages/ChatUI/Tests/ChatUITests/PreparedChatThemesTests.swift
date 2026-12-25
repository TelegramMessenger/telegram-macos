import XCTest
import Foundation
import ColorPalette
import SwiftSignalKit
import TelegramCore
import ThemeSettings
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
@testable import TelegramTheme

final class PreparedChatThemesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        purgeImageCachesForMemoryPressure()
    }

    static func presentation(fontSize: CGFloat = 13, palette: ColorPalette = nightAccentPalette, scale: CGFloat = 2) -> TelegramPresentationTheme {
        generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: fontSize, wallpaper: ThemeWallpaper(), liquidGlass: false, scaleFactor: scale)
    }

    static func cloudTheme(id: Int64 = 1, colour: UInt32 = 0x5588aa, settings: [TelegramThemeSettings]? = nil) -> TelegramTheme {
        let resolved = settings ?? [TelegramThemeSettings(baseTheme: .tinted, accentColor: colour, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: .color(colour))]
        return TelegramTheme(id: id, accessHash: 0, slug: "test-\(id)", emoticon: "🎨\(id)", title: "Test", file: nil, settings: resolved, isCreator: false, isDefault: false, installCount: nil)
    }

    func testBackgroundPreparationDeduplicationCancellationAndEmptyCatalog() {
        let prepared = expectation(description: "bg")
        let d1 = preparedChatThemes(presentation: .single(Self.presentation()), themes: .single([Self.cloudTheme()]), cacheWallpaper: { w in
            XCTAssertFalse(Thread.isMainThread)
            return .single(w)
        }).start(next: { themes in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(themes.first?.1.wallpaper.wallpaper, .color(0x5588aa))
            XCTAssertEqual(themes.first?.1.backgroundMode, .color(color: PlatformColor(rgb: 0x5588aa).cgColor))
            prepared.fulfill()
        })
        wait(for: [prepared], timeout: 3); d1.dispose()

        let queue = Queue(name: "PreparedChatThemesTests")
        let base = Self.presentation()
        let dedupIn = ValuePromise<TelegramPresentationTheme>(base, ignoreRepeated: false)
        let reads = Atomic<Int>(value: 0)
        var emissions = 0
        let first = expectation(description: "dedup")
        let d2 = preparedChatThemes(presentation: dedupIn.get(), themes: .single([Self.cloudTheme()]), cacheWallpaper: { w in
            _ = reads.modify { $0 + 1 }; return .single(w)
        }, queue: queue).start(next: { _ in emissions += 1; first.fulfill() })
        wait(for: [first], timeout: 3)
        for _ in 0..<10 { dedupIn.set(base.withUpdatedWallpaper(base.wallpaper)) }
        let drained = expectation(description: "drained")
        queue.justDispatch { DispatchQueue.main.async { drained.fulfill() } }
        wait(for: [drained], timeout: 3)
        XCTAssertEqual(reads.with { $0 }, 1); XCTAssertEqual(emissions, 1); d2.dispose()

        let cancelQueue = Queue(name: "PreparedChatThemesCancel")
        let gate = DispatchSemaphore(value: 0)
        cancelQueue.justDispatch { gate.wait() }
        let cancelIn = ValuePromise<TelegramPresentationTheme>(Self.presentation(), ignoreRepeated: false)
        let cancelled = expectation(description: "latest")
        var sizes: [CGFloat] = []
        let d3 = preparedChatThemes(presentation: cancelIn.get(), themes: .single([Self.cloudTheme()]), cacheWallpaper: { .single($0) }, queue: cancelQueue).start(next: { sizes.append($0[0].1.fontSize); cancelled.fulfill() })
        cancelIn.set(Self.presentation(fontSize: 17))
        let emptyDone = expectation(description: "empty")
        let replaceDone = expectation(description: "replace")
        var emptyCounts: [Int] = []
        let emptyIn = ValuePromise<[TelegramTheme]>([])
        let d4 = preparedChatThemes(presentation: .single(base), themes: .single([]), cacheWallpaper: { _ in XCTFail(); return .never() }, queue: cancelQueue).start(next: {
            XCTAssertTrue(Thread.isMainThread); emptyCounts.append($0.count)
        }, completed: { XCTAssertTrue(Thread.isMainThread); XCTAssertEqual(emptyCounts, [0]); emptyDone.fulfill() })
        let d5 = preparedChatThemes(presentation: .single(base), themes: emptyIn.get(), cacheWallpaper: { .single($0) }, queue: cancelQueue).start(next: { emptyCounts.append($0.count); replaceDone.fulfill() })
        XCTAssertTrue(emptyCounts.isEmpty)
        emptyIn.set([Self.cloudTheme()])
        gate.signal()
        wait(for: [cancelled, emptyDone, replaceDone], timeout: 3)
        XCTAssertEqual(sizes, [17]); XCTAssertEqual(emptyCounts, [0, 1])
        d3.dispose(); d4.dispose(); d5.dispose()
    }

    func testPaletteReuseLifetimeWallpaperUpdatesAndLightDarkMatching() throws {
        let input = ValuePromise(Self.presentation())
        let catalog = ValuePromise([Self.cloudTheme()])
        var current: TelegramPresentationTheme?
        let d1 = preparedChatThemes(presentation: input.get(), themes: catalog.get(), cacheWallpaper: { .single($0) }, queue: .mainQueue()).start(next: { current = $0.first?.1 })
        defer { d1.dispose() }
        weak var initial = try XCTUnwrap(current?.colors)
        for size: CGFloat in [14, 16, 13] {
            input.set(Self.presentation(fontSize: size))
            XCTAssertEqual(current?.fontSize, size); XCTAssertIdentical(current?.colors, initial)
        }
        let replacement = Self.cloudTheme(colour: 0xaa8855)
        catalog.set([replacement])
        XCTAssertNil(initial); XCTAssertEqual(current?.colors, replacement.settings?.first?.palette); XCTAssertEqual(current?.wallpaper.wallpaper, .color(0xaa8855))
        weak var updated = try XCTUnwrap(current?.colors)
        input.set(Self.presentation(palette: whitePalette))
        XCTAssertNil(current); XCTAssertNil(updated)
        input.set(Self.presentation())
        XCTAssertEqual(current?.colors, replacement.settings?.first?.palette)
        weak var restored = try XCTUnwrap(current?.colors)
        catalog.set([])
        XCTAssertNil(current); XCTAssertNil(restored)

        let base = Self.presentation().withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0x112233), associated: nil))
        let fallback = Self.cloudTheme(id: 2, settings: [TelegramThemeSettings(baseTheme: .tinted, accentColor: 0x778899, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: nil)])
        let wallpapers = ValuePipe<Wallpaper>()
        var list: [TelegramPresentationTheme] = []
        var deliveries = 0
        let d2 = preparedChatThemes(presentation: .single(base), themes: .single([fallback, Self.cloudTheme()]), cacheWallpaper: { w in
            XCTAssertEqual(w, .color(0x5588aa)); return wallpapers.signal()
        }, queue: .mainQueue()).start(next: { deliveries += 1; list = $0.map(\.1) })
        XCTAssertEqual(deliveries, 0)
        wallpapers.putNext(.color(0xabcdef))
        XCTAssertEqual(list.map(\.wallpaper.wallpaper), [.color(0x112233), .color(0xabcdef)])
        weak var firstTheme = try XCTUnwrap(list.last); weak var colors = firstTheme?.colors
        wallpapers.putNext(.color(0xaabbcc))
        XCTAssertNil(firstTheme); XCTAssertIdentical(list.last?.colors, colors)
        d2.dispose(); list.removeAll(); XCTAssertNil(colors)
        wallpapers.putNext(.color(0xdd0000)); XCTAssertEqual(deliveries, 2)

        let dark = TelegramThemeSettings(baseTheme: .tinted, accentColor: 0xff0000, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: .color(0xff0000))
        let light = TelegramThemeSettings(baseTheme: .day, accentColor: 0x00ff00, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: .color(0x00ff00))
        let both = Self.cloudTheme(id: 2, settings: [dark, light])
        let ldInput = ValuePromise(Self.presentation())
        var ldList: [TelegramPresentationTheme] = []
        let d3 = preparedChatThemes(presentation: ldInput.get(), themes: .single([Self.cloudTheme(), both]), cacheWallpaper: { .single($0) }, queue: .mainQueue()).start(next: { ldList = $0.map(\.1) })
        defer { d3.dispose() }
        XCTAssertEqual(ldList.count, 2); XCTAssertEqual(ldList.last?.colors, dark.palette); XCTAssertEqual(ldList.last?.wallpaper.wallpaper, .color(0xff0000))
        ldInput.set(Self.presentation(palette: whitePalette))
        XCTAssertEqual(ldList.count, 1); XCTAssertEqual(ldList.first?.colors, light.palette); XCTAssertEqual(ldList.first?.wallpaper.wallpaper, .color(0x00ff00))
        ldInput.set(Self.presentation())
        XCTAssertEqual(ldList.count, 2); XCTAssertEqual(ldList.last?.colors, dark.palette)
    }

    func testCompletionOrderingReplacementRacesAndClear() throws {
        var presSub: Subscriber<TelegramPresentationTheme, NoError>?, catSub: Subscriber<[TelegramTheme], NoError>?
        var releases = 0
        let signal = preparedChatThemes(presentation: Signal { presSub = $0; return ActionDisposable { releases += 1 } }, themes: Signal { catSub = $0; return ActionDisposable { releases += 1 } }, cacheWallpaper: { .single($0) }, queue: .mainQueue())
        for catalogFirst in [true, false] {
            var sizes: [CGFloat] = [], completions = 0
            let d = signal.start(next: { sizes.append(contentsOf: $0.map(\.1.fontSize)) }, completed: { completions += 1 })
            let p = try XCTUnwrap(presSub), c = try XCTUnwrap(catSub)
            if catalogFirst {
                c.putNext([Self.cloudTheme()]); c.putCompletion(); XCTAssertTrue(sizes.isEmpty && completions == 0)
                p.putNext(Self.presentation()); p.putNext(Self.presentation(fontSize: 17)); XCTAssertEqual(sizes, [13, 17]); p.putCompletion()
            } else {
                p.putNext(Self.presentation()); p.putCompletion(); XCTAssertTrue(sizes.isEmpty && completions == 0)
                c.putNext([Self.cloudTheme()]); c.putNext([Self.cloudTheme()]); XCTAssertEqual(sizes, [13]); c.putCompletion()
            }
            XCTAssertEqual(completions, 1); d.dispose(); XCTAssertEqual(releases, catalogFirst ? 2 : 4)
        }

        let input = ValuePromise<[TelegramTheme]>([Self.cloudTheme()], ignoreRepeated: false)
        let pending = Promise<Wallpaper>()
        let initial = expectation(description: "init"), loading = expectation(description: "load"), replaced = expectation(description: "rep"), cleared = expectation(description: "clr")
        var values: [[Wallpaper]] = []
        let d1 = preparedChatThemes(presentation: .single(Self.presentation()), themes: input.get(), cacheWallpaper: { w in
            if w == .color(0xaa8855) { loading.fulfill(); return pending.get() }
            return .single(w)
        }).start(next: { themes in
            values.append(themes.map(\.1.wallpaper.wallpaper))
            if themes.isEmpty { cleared.fulfill() } else if values.count == 1 { initial.fulfill() } else { replaced.fulfill() }
        })
        wait(for: [initial], timeout: 3)
        input.set([Self.cloudTheme(colour: 0xaa8855)]); wait(for: [loading], timeout: 3)
        XCTAssertEqual(values, [[.color(0x5588aa)]])
        pending.set(.single(.color(0xaa8855))); wait(for: [replaced], timeout: 3)
        XCTAssertEqual(values, [[.color(0x5588aa)], [.color(0xaa8855)]])
        input.set([]); wait(for: [cleared], timeout: 3)
        XCTAssertEqual(values.last, []); d1.dispose()

        let raceIn = ValuePromise<[TelegramTheme]>([Self.cloudTheme()], ignoreRepeated: false)
        let oldPending = Promise<Wallpaper>()
        let oldLoad = expectation(description: "old"), newReady = expectation(description: "new"), drained = expectation(description: "drain")
        var raceValues: [Wallpaper] = []
        let d2 = preparedChatThemes(presentation: .single(Self.presentation()), themes: raceIn.get(), cacheWallpaper: { w in
            if w == .color(0x5588aa) { oldLoad.fulfill(); return oldPending.get() }
            return .single(w)
        }).start(next: { raceValues.append($0[0].1.wallpaper.wallpaper); newReady.fulfill() })
        wait(for: [oldLoad], timeout: 3)
        raceIn.set([Self.cloudTheme(colour: 0xaa8855)]); wait(for: [newReady], timeout: 3)
        oldPending.set(.single(.color(0x5588aa)))
        DispatchQueue.main.async { drained.fulfill() }; wait(for: [drained], timeout: 3)
        XCTAssertEqual(raceValues, [.color(0xaa8855)]); d2.dispose()
    }

    func testBackgroundCacheReuseEvictionRetentionEmoticonsAndDisplaySettings() {
        let image = LoomImage(size: CGSize(width: 10, height: 10))
        let mode = TableBackgroundMode.background(image: image, intensity: nil, colors: nil, rotation: nil)
        let size = CGSize(width: 1040, height: 1580)
        cacheBackground(.none, palette: nightAccentPalette, size: size, background: mode)
        let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: LocalFileMediaResource(fileId: 372918), progressiveSizes: [], immediateThumbnailData: nil)
        let customWallpaper = ThemeWallpaper(wallpaper: .custom(rep, blurred: false), associated: nil)
        let red = nightAccentPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff0000))), green = nightAccentPalette.withAccentColor(PaletteAccentColor(PlatformColor(0x00ff00)))
        cacheBackground(customWallpaper.wallpaper, palette: red, size: size, background: mode)

        let bg = expectation(description: "bgCache")
        DispatchQueue.global().async {
            for fontSize: CGFloat in [13, 17] {
                guard case let .background(cached, _, _, _) = Self.presentation(fontSize: fontSize).backgroundMode else { return XCTFail() }
                XCTAssertTrue(cached == image)
            }
            for palette in [red, green] {
                guard case let .background(cached, _, _, _) = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: customWallpaper, liquidGlass: false).backgroundMode else { return XCTFail() }
                XCTAssertTrue(cached == image)
            }
            bg.fulfill()
        }
        wait(for: [bg], timeout: 3)
        XCTAssertNil(cachedBackground(customWallpaper.wallpaper, palette: whitePalette, size: size))

        let base = Self.presentation(scale: 1)
        cacheBackground(customWallpaper.wallpaper, palette: base.colors, size: base.backgroundSize, background: mode, scaleFactor: base.scaleFactor)
        let first = base.withUpdatedWallpaper(customWallpaper)
        XCTAssertEqual(first.controllerBackgroundMode, mode)
        purgeImageCachesForMemoryPressure()
        XCTAssertEqual(base.withUpdatedWallpaper(customWallpaper, retainingBackgroundFrom: first).controllerBackgroundMode, mode)

        let emo = ThemeWallpaper(wallpaper: .emoticon("🎨"), associated: nil)
        XCTAssertEqual(base.withUpdatedWallpaper(emo).withUpdatedEmoticonThemes([(.emoticon("🎨"), base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0xff0000), associated: nil)))]).backgroundMode, .color(color: PlatformColor(rgb: 0xff0000).cgColor))
        XCTAssertEqual(base.withUpdatedWallpaper(emo).withUpdatedEmoticonThemes([(.emoticon("🎨"), base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .color(0x00ff00), associated: nil)))]).backgroundMode, .color(color: PlatformColor(rgb: 0x00ff00).cgColor))

        for derived in [base.withUpdatedColors(whitePalette), base.withUpdatedWallpaper(ThemeWallpaper()), base.withUpdatedBackgroundSize(CGSize(width: 80, height: 55)), base.withUpdatedChatMode(false), base.withUpdatedEmoticonThemes([])] {
            XCTAssertEqual(derived.scaleFactor, 1); XCTAssertFalse(derived.liquidGlass); XCTAssertEqual(derived.liteMode, base.liteMode)
        }
    }
}
