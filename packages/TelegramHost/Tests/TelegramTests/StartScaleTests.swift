import Foundation
import InAppSettings
import LoomNavigation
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
        let usual = Platform.current, usualScale = System.backingScale, folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer {
            Platform.install(usual)
            System.updateScaleFactor(usualScale)
            try? FileManager.default.removeItem(at: folder)
        }
        let area = CGRect(x: 0, y: 0, width: 1920, height: 1080), screens = [PlatformScreen(displayID: 1, frame: area, visibleFrame: area, backingScaleFactor: 1)]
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
            XCTAssertEqual(start.window.minSize, CGSize(width: 380, height: 500))

            XCTAssertEqual(System.backingScale, scale)
            XCTAssertEqual(changes.count, number + 1)
            XCTAssertEqual(LottieAnimationEntryKey(key: .bundle("sticker"), size: .zero).backingScale, Int(scale.rounded(.up)))
            XCTAssertTrue(Self.wait { theme.scaleFactor == scale }, "the theme is still drawn for \(theme.scaleFactor)")
        }
    }

    func testTheWindowFollowsTheInterfaceScale() {
        let scale = FastSettings.interfaceScale
        defer {
            FastSettings.interfaceScale = scale
            LoomWindowScale.shared.setPercent(100)
        }
        withExtendedLifetime(StartScale(frame: .zero)) {
            for percent in [125, 150] {
                FastSettings.interfaceScale = percent
                XCTAssertEqual(LoomWindowScale.shared.percent, percent)
            }
        }
        FastSettings.interfaceScale = 175
        XCTAssertEqual(LoomWindowScale.shared.percent, 150)
    }

    func testTheMinimumOfTheWindowFitsTheSmallestScreen() {
        func minimum(_ size: CGSize = TelegramStart.size, _ areas: CGSize...) -> CGSize {
            TelegramStart.minimumSize(for: size, on: areas.map { PlatformScreen(displayID: nil, frame: .zero, visibleFrame: CGRect(origin: .zero, size: $0), backingScaleFactor: 1) })
        }
        let usual = CGSize(width: 380, height: 550), large = CGSize(width: 1920, height: 1040)
        XCTAssertEqual(minimum(), usual)
        XCTAssertEqual(minimum(TelegramStart.size, large), CGSize(width: 380, height: 480))
        XCTAssertEqual(minimum(TelegramStart.size, CGSize(width: 1280, height: 630)), CGSize(width: 380, height: 275))
        XCTAssertEqual(minimum(TelegramStart.size, large, CGSize(width: 960, height: 492)), CGSize(width: 380, height: 206))
        XCTAssertEqual(minimum(TelegramStart.size, large, CGSize(width: 320, height: 900)), CGSize(width: 320, height: 410))
        XCTAssertEqual(minimum(CGSize(width: 300, height: 700), large), CGSize(width: 300, height: 480))
        XCTAssertEqual(minimum(CGSize(width: 700, height: 400), large), CGSize(width: 380, height: 400))
    }

    func testTheMinimumOfTheWindowFitsAQuarterOfItsScreen() {
        func minimum(_ size: CGSize, _ area: CGSize) -> CGSize {
            TelegramStart.minimumSize(for: size, on: [PlatformScreen(displayID: nil, frame: .zero, visibleFrame: CGRect(origin: .zero, size: area), backingScaleFactor: 1)])
        }
        XCTAssertEqual(minimum(TelegramStart.size, CGSize(width: 1920, height: 1080)).height, 500)
        XCTAssertEqual(minimum(TelegramStart.size, CGSize(width: 1366, height: 768)).height, 344)
        XCTAssertEqual(minimum(TelegramStart.size, CGSize(width: 2560, height: 1440)).height, 550)
        XCTAssertLessThanOrEqual(minimum(TelegramStart.size, CGSize(width: 1280, height: 360)).height, 140)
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

    func telegram(_ arguments: [String], home: URL, _ environment: [String: String] = [:]) -> Process {
        let process = Process()
        #if os(Windows)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram.exe")
        #else
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram")
        #endif
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path, "XDG_CONFIG_HOME": home.path, "XDG_DATA_HOME": home.path]) { $1 }.merging(environment) { $1 }
        return process
    }

    func finish(_ process: Process) throws -> String {
        let output = Pipe()
        process.standardError = output
        try process.run()
        defer { process.waitUntilExit() }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    static func wait(_ seconds: Double = 60, until isReady: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: seconds)
        while !isReady() {
            guard Date() < limit else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    func wait(until isReady: () -> Bool) -> Bool { Self.wait(until: isReady) }
}
