import AppWiring
import Foundation
import InAppSettings
import LoomNavigation
import LoomUI
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import XCTest
@testable import TelegramStart

final class StartScaleTests: XCTestCase {
    private static var started: TelegramStart?

    func testTheAppTakesTheScaleOfItsScreenAndFollowsItsWindow() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testTheAppTakesTheScaleOfItsScreenAndFollowsItsWindow") }
        addTeardownBlock { [usualScale = System.backingScale] in System.updateScaleFactor(usualScale) }
        let area = CGRect(x: 0, y: 0, width: 1920, height: 1080), screens = [PlatformScreen(displayID: 1, frame: area, visibleFrame: area, backingScaleFactor: 1)]
        install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        System.updateScaleFactor(2)

        let start = try TelegramStart(folder: newFolder(), size: TelegramStart.size, warn: { _ in })
        Self.started = start

        XCTAssertEqual(System.backingScale, 1)
        XCTAssertEqual(theme.scaleFactor, 1)
        let changes = Atomic(value: 0)
        let observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: start.window, queue: nil) { _ in _ = changes.modify { $0 + 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        for (number, scale) in [CGFloat(2), 1.25, 1].enumerated() {
            start.window.backingScaleFactor = scale
            XCTAssertEqual(start.window.minSize, CGSize(width: 380, height: 508))

            XCTAssertEqual(System.backingScale, scale)
            XCTAssertEqual(changes.with { $0 }, number + 1)
            XCTAssertEqual(LottieAnimationEntryKey(key: .bundle("sticker"), size: .zero).backingScale, Int(scale.rounded(.up)))
            XCTAssertTrue(Self.wait { theme.scaleFactor == scale }, "the theme is still drawn for \(theme.scaleFactor)")
        }
    }

    func testTheWindowFollowsTheInterfaceScale() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testTheWindowFollowsTheInterfaceScale") }
        let scale = DeviceSettings.interfaceScale
        defer {
            DeviceSettings.interfaceScale = scale
            LoomWindowScale.shared.setPercent(100)
        }
        withExtendedLifetime(StartScale(frame: .zero)) {
            for percent in [125, 150] {
                DeviceSettings.interfaceScale = percent
                XCTAssertEqual(LoomWindowScale.shared.percent, percent)
            }
        }
        DeviceSettings.interfaceScale = 175
        XCTAssertEqual(LoomWindowScale.shared.percent, 150)
    }

    func testTheMinimumOfTheWindowFitsTheSmallestScreen() {
        func screen(_ width: CGFloat, _ height: CGFloat, _ scale: CGFloat = 1) -> PlatformScreen {
            PlatformScreen(displayID: nil, frame: .zero, visibleFrame: CGRect(x: 0, y: 0, width: width, height: height), backingScaleFactor: scale)
        }
        let start = TelegramStart.size, large = screen(2560, 1400), scaled = screen(1280, 688, 1.5)
        let chat = CGSize(width: 400, height: 550)
        XCTAssertEqual(TelegramStart.minimumSize(for: start, on: []), CGSize(width: 380, height: 550))
        for (area, height) in [(scaled, CGFloat(312)), (screen(1366, 728), 332), (large, 550), (screen(1280, 630), 283)] {
            XCTAssertEqual(TelegramStart.minimumSize(for: start, on: [area]), CGSize(width: 380, height: height))
            let change = folderWindow(CGRect(origin: .zero, size: start), screen: area.visibleFrame, fixed: false, width: 80, delta: 80, onRight: false)
            XCTAssertEqual(TelegramStart.minimumSize(for: start, on: [area], minimum: change.minimum), CGSize(width: 460, height: height))
            XCTAssertEqual(TelegramStart.minimumSize(for: CGSize(width: 500, height: 600), on: [area], minimum: chat), CGSize(width: 400, height: height))
        }
        XCTAssertEqual(TelegramStart.minimumSize(for: start, on: [large, screen(960, 492)]), CGSize(width: 380, height: 214))
        XCTAssertEqual(TelegramStart.minimumSize(for: start, on: [scaled, screen(320, 900)]), CGSize(width: 160, height: 312))
        XCTAssertEqual(TelegramStart.minimumSize(for: CGSize(width: 300, height: 700), on: [large]), CGSize(width: 300, height: 550))
        XCTAssertEqual(TelegramStart.minimumSize(for: CGSize(width: 700, height: 400), on: [large]), CGSize(width: 380, height: 400))
    }
}

class FolderTestCase: XCTestCase {
    private(set) var folder: URL!
    var root: URL { folder.appendingPathComponent("root") }

    override func setUpWithError() throws { folder = try newFolder() }

    func program(_ arguments: [String], root: Bool = true, environment: [String: String] = [:]) -> Process {
        telegram((root ? ["--root", self.root.path] : []) + arguments + ["--shot", folder.appendingPathComponent("shot.png").path, "--tree", folder.appendingPathComponent("tree.json").path], home: folder, environment)
    }

    func run(_ arguments: [String], root: Bool = true, environment: [String: String] = [:]) throws -> (status: Int32, elements: [[String: Any]], log: String) {
        let process = program(arguments, root: root, environment: environment), tree = folder.appendingPathComponent("tree.json")
        try? FileManager.default.removeItem(at: tree)
        let log = try finish(process)
        let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]
        return (process.terminationStatus, saved ?? [], log)
    }

    func texts(_ elements: [[String: Any]]) -> Set<String> { Set(elements.compactMap { $0["text"] as? String }) }
}

extension XCTestCase {
    #if os(macOS)
    static let isMac = true, mainKey = "cmd"
    #else
    static let isMac = false, mainKey = "ctrl"
    #endif

    func runAlone(_ test: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        let name = "TelegramTests.\(type(of: self))/" + test
        process.arguments = Self.isMac ? ["-XCTest", name, Bundle(for: type(of: self)).bundlePath] : [name]
        process.environment = ProcessInfo.processInfo.environment.merging(["TELEGRAM_TEST_ALONE": "1"]) { $1 }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "the app failed in its own process")
    }

    func telegram(_ arguments: [String], home: URL, _ environment: [String: String] = [:]) -> Process {
        let process = Process()
        #if os(Windows)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram.exe")
        #elseif os(macOS)
        process.executableURL = Bundle.main.url(forAuxiliaryExecutable: "Telegram")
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

    func install(_ platform: PlatformServicing) {
        let usual = Platform.current
        addTeardownBlock { Platform.install(usual) }
        Platform.install(platform)
    }

    func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        #if os(macOS)
        UserDefaults.standard.removePersistentDomain(forName: "org.telegram.gpui.tests")
        #endif
        return folder
    }
}
