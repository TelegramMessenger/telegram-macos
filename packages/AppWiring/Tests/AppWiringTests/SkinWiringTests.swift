import AppWiring
import ColorPalette
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SettingsUI
import SwiftSignalKit
import TelegramTheme
import ThemeSettings
import XCTest

final class SkinWiringTests: WiringTestCase {
    private var following: Disposable?

    override func tearDown() {
        following?.dispose()
        super.tearDown()
    }

    func testTheStoredThemeIsShownAtOnceAndFollowed() throws {
        let manager = try account().sharedContext.accountManager, stored = expectation(description: "stored")
        _ = updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedPalette(nightAccentPalette).withUpdatedBubbled(true) }.start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
        XCTAssertFalse(theme.colors.isDark)
        var windows = 0
        following = AppTheme.follow(manager, launch: .read(manager, systemIsDark: true), scale: .single(System.backingScale)) { apply in
            windows += 1
            apply(nil)
        }
        XCTAssertTrue(windows == 1 && theme.colors.isDark && theme.bubbled)
        _ = updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedPalette(dayClassicPalette) }.start()
        waitUntil("the changed theme") { !theme.colors.isDark }
        XCTAssertEqual(windows, 2)
        XCTAssertNotNil(TelegramSkins.shared.persistTheme)
        following?.dispose()
        XCTAssertNil(TelegramSkins.shared.persistTheme)
    }

    func testAChangeOfTheSkinGivesTheWindowsTheirBlurAgain() throws {
        let shared = try account().sharedContext
        defer { LoomSkinHost.chromeChanged = nil }
        shared.followSkin(); shared.baseSettingsChanged()
        let blur = System.blurEnabled; System.blurEnabled.toggle()
        LoomSkinHost.chromeChanged?()
        XCTAssertEqual(System.blurEnabled, blur)
    }

    func testEveryAppStartsWithTheNormalLookAndOffersItsSkins() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("skins-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let environment = LoomUIEnvironment(overrides: folder, requireSignatures: true) { LoomUIContext(theme: .light, localize: { $0 }) }
        let updates = AppScreenUpdates(resolver: environment.resolver, stamp: AppStamp([:]), source: nil, verify: { _, _, _ in false }) { nil }
        updates.installWithSkins()
        XCTAssertNotNil(LoomModals.skinned)
        XCTAssertNotNil(NavigationBarStyle.skinned)
        updates.launch()
        var catalogs: [Value] = []
        let stop = AppData.skins.0 { catalogs.append($0) }
        func catalog(_ key: String) -> Value? { if case let .record(record)? = catalogs.last { record[key] } else { nil } }
        waitUntil("the catalog") { catalog("busy") == .bool(false) }
        XCTAssertEqual(catalog("selected"), .string("builtin"))
        XCTAssertNil(LoomScreenResolver.activeSkin?())
        stop()
    }
}
