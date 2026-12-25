import Foundation
import LoomUI
import LottiePlayer
import PlatformServices
import TelegramTheme
import XCTest
@testable import TelegramStart

private final class Changes: @unchecked Sendable {
    var count = 0
}

final class StartScaleTests: XCTestCase {
    private static var started: TelegramStart?

    func testTheAppTakesTheScaleOfItsScreenAndFollowsItsWindow() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testTheAppTakesTheScaleOfItsScreenAndFollowsItsWindow") }
        let usual = Platform.current, usualScale = System.backingScale
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer {
            Platform.install(usual)
            System.updateScaleFactor(usualScale)
            try? FileManager.default.removeItem(at: folder)
        }
        let area = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let screens = [PlatformScreen(displayID: 1, frame: area, visibleFrame: area, backingScaleFactor: 1)]
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        System.updateScaleFactor(2)

        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in })
        Self.started = start

        XCTAssertEqual(System.backingScale, 1)
        XCTAssertEqual(theme.scaleFactor, 1)
        let changes = Changes()
        let observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: start.window, queue: nil) { _ in changes.count += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        for (number, scale) in [CGFloat(2), 1.25, 1].enumerated() {
            start.window.backingScaleFactor = scale

            XCTAssertEqual(System.backingScale, scale)
            XCTAssertEqual(changes.count, number + 1)
            XCTAssertEqual(LottieAnimationEntryKey(key: .bundle("sticker"), size: .zero).backingScale, Int(scale.rounded(.up)))
            XCTAssertTrue(wait { theme.scaleFactor == scale }, "the theme is still drawn for \(theme.scaleFactor)")
        }
    }
}

extension XCTestCase {
    func runAlone(_ test: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["TelegramTests.\(type(of: self))/" + test]
        process.environment = ProcessInfo.processInfo.environment.merging(["TELEGRAM_TEST_ALONE": "1"]) { $1 }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the app failed in its own process")
    }

    func wait(until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 30)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }
}
