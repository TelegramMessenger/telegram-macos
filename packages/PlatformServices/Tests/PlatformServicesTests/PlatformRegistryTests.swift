import XCTest
@testable import PlatformServices

final class PlatformRegistryTests: XCTestCase {
    func testInstalledServicesReplaceTheDiscoveredOnes() {
        let previous = Platform.current
        let installed = HeadlessPlatform()
        Platform.install(installed)
        XCTAssertTrue(Platform.current === installed)
        Platform.install(previous)
        XCTAssertTrue(Platform.current === previous)
    }

    func testWithoutAProviderTheRegistryFallsBackToHeadless() {
        XCTAssertNil(Platform.linkedProvider)
        XCTAssertNil(Platform.headless().makeExternalVideoPlayer())
        XCTAssertNil(Platform.headless().makeH264Encoder(PlatformH264EncoderConfiguration(width: 64, height: 64, frameRate: 30, keyFrameInterval: 30, bitRate: 100_000, timescale: 90000)))
        XCTAssertTrue(Platform.current is HeadlessPlatform)
        XCTAssertNil(Platform.current.application.competingWindow(excluding: nil))

        XCTAssertEqual(Platform.current.sounds.outputLatency, 0)
        let recognition = Platform.current.languageRecognition
        XCTAssertTrue(recognition === HeadlessPlatform().languageRecognition)
        XCTAssertEqual(recognition.sentences(in: "One. Two."), ["One. ", "Two."])
        XCTAssertEqual(recognition.hypotheses(for: "The weather is nice today.", maximum: 1).keys.map(\.rawValue), ["en"])
        XCTAssertNil(Platform.current.jpegData(NSObject(), quality: 1))
        XCTAssertNil(Platform.current.jpegData(NSObject(), quality: 0.1, maximumPixelSize: 90))
        XCTAssertNil(Platform.current.pngData(NSObject()))
        XCTAssertNil(Platform.current.imageData(NSObject(), typeIdentifier: "public.png"))
        XCTAssertNil(Platform.current.tiffData(NSObject()))
        Platform.current.application.showDefinition("word", at: .zero, in: NSObject())
        let factory = Platform.current.glass
        factory.enabled = true
        XCTAssertFalse(factory.available)
        XCTAssertFalse(factory.enabled)
        XCTAssertNil(factory.makeGroup(flipped: true, spacing: 5))
        XCTAssertNil(Platform.headless().modelPreview)
        XCTAssertNil(Platform.headless().videoMessageMovies)
        XCTAssertNil(Platform.headless().cameraVideoRecorder(queue: .main))
        XCTAssertNil(Platform.headless().makeStoryCamera())
    }

    func testConcurrentCallersShareOneProviderAndItsNamedPasteboards() {
        let previous = Platform.current, installed = HeadlessPlatform(), lock = NSLock()
        defer { Platform.install(previous) }
        var found = Set<ObjectIdentifier>(), boards = Set<ObjectIdentifier>()
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            if index % 8 == 0 { Platform.install(installed) }
            let current = Platform.current, board = installed.pasteboard(named: "\(index % 4)")
            board.setString("\(index)", forType: PlatformPasteboardType("\(index)"))
            lock.withLock { found.insert(ObjectIdentifier(current)); boards.insert(ObjectIdentifier(board)) }
        }
        XCTAssertTrue(found.isSubset(of: [ObjectIdentifier(previous), ObjectIdentifier(installed)]))
        XCTAssertTrue(Platform.current === installed)
        XCTAssertEqual(boards.count, 4)
        for index in 0..<400 {
            XCTAssertEqual(installed.pasteboard(named: "\(index % 4)").string(forType: PlatformPasteboardType("\(index)")), "\(index)")
        }
    }

    func testFallbackScreensAndGlassAcceptPortableValues() {
        let platform = HeadlessPlatform()
        XCTAssertNil(platform.screens.main)
        XCTAssertNil(platform.screens.primary)
        XCTAssertTrue(platform.screens.all.isEmpty)
        XCTAssertNil(platform.screens.screen(for: CGRect(x: 0, y: 0, width: 10, height: 10)))
        func style(_ alpha: CGFloat) -> PlatformGlassStyle {
            PlatformGlassStyle(cornerRadius: 8, hasShadow: true, hasBorder: true, tintAlpha: 0.3, forceAppearance: nil,
                               customTint: PlatformColor(red: 1, green: 0, blue: 0, alpha: alpha), forceBlur: false,
                               background: PlatformColor(space: .displayP3, components: [1, 1, 1, 1]), dark: false, darkBorder: false)
        }
        XCTAssertEqual(style(0.5), style(0.5))
        XCTAssertNotEqual(style(0.5), style(0))
        XCTAssertNil(platform.glass.makeSurface(style(0.5)))
    }

    func testAPlatformWithoutAWebViewHostsNoEmbedAndRunsNoneOfIt() {
        for (site, referrer) in [("https://a.test/b?c", "https://a.test"), ("HTTP://a.test", "http://a.test"), ("", nil), ("file:///a", nil), ("tg://resolve?domain=a", nil)] {
            let embed = PlatformWebEmbed(url: "https://example.com", html: "<p></p>", site: site, scrolls: true, restrict: { _ in XCTFail() },
                                         decide: { _, _ in XCTFail() }, receive: { _, _ in XCTFail() })
            XCTAssertNil(HeadlessPlatform().webEmbed(embed))
            XCTAssertEqual(embed.referrer, referrer)
        }
    }

    func testImagesKeepPixelsScaleAndRejectWrongSizes() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 64, 0, 64]))
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, scale: 2, pixels: pixels))
        XCTAssertEqual(image.pixels, pixels)
        XCTAssertEqual(image.size, CGSize(width: 1, height: 0.5))
        XCTAssertNil(PlatformImage(width: 2, height: 2, pixels: pixels))
        XCTAssertNil(PlatformImage(width: .max, height: 2, pixels: pixels))
        XCTAssertNil(PlatformImage(width: 0, height: 0, pixels: PlatformPixels(premultipliedRGBA: Data())))
    }

    func testImagesAverageDownAndRepeatUpWithoutPlatformStorage() throws {
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 0, 100, 0, 0, 100, 0, 40, 0, 100, 0, 0, 80, 200]))))
        XCTAssertEqual(image.pixels(width: 1, height: 1)?.premultipliedRGBA, Data([25, 10, 20, 100]))
        XCTAssertEqual(image.resized(width: 4, height: 2)?.pixels?.premultipliedRGBA.prefix(16), Data([0, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 100, 100, 0, 0, 100]))
        XCTAssertNil(image.pixels(width: 0, height: 1))
        XCTAssertNil(image.pixels(width: 1, height: 1, colorSpace: .named("unknown")))
    }

    func testHeadlessApplicationListsNoWindows() {
        let application = HeadlessPlatform().application
        XCTAssertNil(application.window(number: 1))
        XCTAssertEqual(application.windowNumber(at: .zero, below: 0), 0)
        XCTAssertTrue(application.openWindows.isEmpty && !application.hasModalWindow)
    }

    func testHeadlessInputKnowsNoLayoutAndMayNotMonitor() {
        let input = HeadlessPlatform().input
        XCTAssertNil(input.latinCharacter(forKeyCode: 0))
        input.requestMonitoringPermission()
        XCTAssertFalse(input.hasMonitoringPermission)
    }

    func testHeadlessFontsCountOneGlyphPerCharacter() {
        let typeface = HeadlessPlatform().fonts.typeface(named: nil, size: 10)
        XCTAssertEqual(typeface.glyphCount(in: "a👩🏽‍🚀"), 2)
        XCTAssertEqual(typeface.width(of: "ab"), 20)
        XCTAssertTrue(typeface.renders("a") && !typeface.renders(""))
    }

    func testUnsupportedImageCopyKeepsThePreviousContents() {
        let board: PlatformPasteboard = MemoryPasteboard()
        XCTAssertTrue(board.copy("keep"))
        let before = board.changeCount
        XCTAssertFalse(board.copyImage(.empty))
        XCTAssertEqual(board.changeCount, before)
        XCTAssertEqual(board.string(forType: .string), "keep")
    }

    func testPictureReaderWithoutAChangeCountKeepsItsFirstChoice() throws {
        struct Reader: PlatformPasteboardReading {
            var filePaths: [String]? { nil }
            func string(forType type: PlatformPasteboardType) -> String? { nil }
            func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? { types.first }
            func data(forType type: PlatformPasteboardType) -> Data? { type == .png ? nil : Data([1]) }
        }
        let load = try XCTUnwrap(Reader().pictureWithoutText)
        XCTAssertNil(load())
    }

    func testMemoryPasteboardCopiesTextAndCountsChanges() {
        let pasteboard = MemoryPasteboard()
        let before = pasteboard.changeCount
        XCTAssertTrue(pasteboard.copy("hello"))
        XCTAssertEqual(pasteboard.string(forType: .string), "hello")
        XCTAssertEqual(pasteboard.availableType(from: [.html, .string]), .string)
        XCTAssertEqual(pasteboard.changeCount, before + 1)
        pasteboard.clearContents()
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertFalse(pasteboard.hasString)
    }

    func testADraggedPictureIsOfferedBeforeItsBytesArrive() {
        let board = MemoryPasteboard()
        _ = board.declareTypes([.png, .string])
        XCTAssertEqual(board.availableType(from: [.tiff, .png]), .png)
        XCTAssertNil(board.data(forType: .png))
        XCTAssertFalse(board.writeFileURLs([]))
        XCTAssertNil(board.availableType(from: [.tiff, .png]))
    }

    func testFileDropPreservesOrderUntilTheNextCopy() {
        let board = MemoryPasteboard()
        let urls = ["a", "b", "a"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        XCTAssertTrue(board.writeFileURLs(urls))
        XCTAssertEqual(board.pasteboardItems.compactMap(\.fileURL), urls)
        XCTAssertEqual(board.filePaths, urls.map(\.path))
        XCTAssertTrue(board.copy("text"))
        XCTAssertEqual(board.pasteboardItems.first?.types, [.string])
        XCTAssertNil(board.filePaths)
    }

    func testObservationCancelsOnce() {
        var cancelled = 0
        let observation = PlatformBlockObservation { cancelled += 1 }
        observation.cancel()
        observation.cancel()
        XCTAssertEqual(cancelled, 1)
    }

    func testNamedPasteboardsAreSharedByName() {
        let platform = HeadlessPlatform()
        let first = platform.pasteboard(named: "drop")
        XCTAssertTrue(first.copy("file"))
        XCTAssertEqual(platform.pasteboard(named: "drop").string(forType: .string), "file")
        XCTAssertNil(platform.pasteboard(named: "other").string(forType: .string))
    }

    func testAWindowFrameBelongsToTheScreenItOverlapsMost() {
        let left = PlatformScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: .zero, backingScaleFactor: 2)
        let right = PlatformScreen(displayID: 2, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), visibleFrame: .zero, backingScaleFactor: 1)
        let screens = FixedScreens([left, right])
        XCTAssertEqual(screens.screen(for: CGRect(x: 900, y: 100, width: 300, height: 300))?.displayID, 2)
        XCTAssertEqual(screens.screen(for: CGRect(x: 700, y: 100, width: 400, height: 300))?.displayID, 1)
        XCTAssertNil(screens.screen(for: CGRect(x: 3000, y: 0, width: 10, height: 10)))
        XCTAssertEqual(screens.screen(for: CGRect(x: 1500, y: 10, width: 0, height: 0))?.displayID, 2)
        XCTAssertEqual(screens.screen(for: CGRect(x: 900, y: 0, width: 200, height: 1)), left)
        XCTAssertEqual(screens.screen(for: CGRect(x: 1100, y: 10, width: -200, height: -10)), left)
        XCTAssertEqual(screens.screen(for: CGRect(x: 1000, y: 0, width: 0, height: 0)), right)
        XCTAssertNil(screens.screen(for: CGRect(x: 2000, y: 0, width: 0, height: 0)))
        XCTAssertEqual(screens.screen(displayID: 1), left)
        XCTAssertNil(screens.screen(displayID: nil))
    }
}

private final class FixedScreens: PlatformScreens {
    let all: [PlatformScreen]
    init(_ all: [PlatformScreen]) { self.all = all }
    var main: PlatformScreen? { all.first }
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
}
