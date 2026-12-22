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
        XCTAssertNil(NSClassFromString(Platform.providerClassNames[0]))
        XCTAssertTrue(Platform.current is HeadlessPlatform)
        XCTAssertEqual(Platform.current.sounds.outputLatency, 0)
        let factory = Platform.current.glass
        factory.enabled = true
        XCTAssertFalse(factory.available)
        XCTAssertFalse(factory.enabled)
        XCTAssertNil(factory.makeGroup(flipped: true, spacing: 5))
    }

    func testHeadlessInputKnowsNoLayoutAndMayNotMonitor() {
        let input = HeadlessPlatform().input
        XCTAssertNil(input.latinCharacter(forKeyCode: 0))
        input.requestMonitoringPermission()
        XCTAssertFalse(input.hasMonitoringPermission)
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
