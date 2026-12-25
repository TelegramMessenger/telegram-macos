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

extension ShareThemeConstructionTests {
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
}
