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
