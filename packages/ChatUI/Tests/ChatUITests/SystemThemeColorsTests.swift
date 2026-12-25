#if canImport(AppKit)
import AppKit
#endif
import Foundation
import PlatformServices
import XCTest
import ColorPalette
import SwiftSignalKit
import ThemeSettings
@testable import TelegramTheme

private final class SwitchedAppearance: PlatformAppearanceSource {
    private var observers: [Int: () -> Void] = [:]
    private var nextObserver = 0
    var isObserved: Bool { !observers.isEmpty }
    var effectiveAppearance = PlatformAppearance.light { didSet { observers.values.forEach { $0() } } }

    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        nextObserver += 1
        let id = nextObserver
        observers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
    }
}

final class SystemThemeColorsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testSignalCoalescingDeduplicationDisposalAndAppearance() {
        let center = NotificationCenter(), colorsChanged = Platform.current.application.notification(.didChangeSystemColors)
        var current = systemPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff0000)))
        var reads = 0
        var values: [ColorPalette] = []
        let changed = expectation(description: "coalesced")
        let d1 = systemThemeColorsSignal(notificationCenter: center, application: Platform.current.application, palette: {
            XCTAssertTrue(Thread.isMainThread)
            reads += 1
            return current.withUpdatedName(current.name)
        }).start(next: { value in
            values.append(value)
            if values.count == 2 { changed.fulfill() }
        })
        XCTAssertEqual(values.count, 1)
        current = systemPalette.withAccentColor(PaletteAccentColor(PlatformColor(0x00ff00)))
        for _ in 0..<5 { center.post(name: colorsChanged, object: nil) }
        current = systemPalette.withAccentColor(PaletteAccentColor(PlatformColor(0x0000ff)))
        center.post(name: colorsChanged, object: nil)
        wait(for: [changed], timeout: 2)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(values.map(\.accent.argb), [PlatformColor(0xff0000).argb, PlatformColor(0x0000ff).argb])
        XCTAssertNotEqual(values[0].colorSignature, values[1].colorSignature)
        d1.dispose()

        let unchangedCenter = NotificationCenter()
        var unchangedReads = 0
        var unchangedValues = 0
        let processed = expectation(description: "unchanged")
        let d2 = systemThemeColorsSignal(notificationCenter: unchangedCenter, application: Platform.current.application, palette: {
            unchangedReads += 1
            if unchangedReads == 2 { processed.fulfill() }
            return systemPalette.withUpdatedName(systemPalette.name)
        }).start(next: { _ in unchangedValues += 1 })
        unchangedCenter.post(name: colorsChanged, object: nil)
        wait(for: [processed], timeout: 2)
        XCTAssertEqual(unchangedValues, 1)
        d2.dispose()

        let cancelCenter = NotificationCenter()
        var cancelReads = 0
        let d3 = systemThemeColorsSignal(notificationCenter: cancelCenter, application: Platform.current.application, palette: {
            cancelReads += 1
            return systemPalette.withUpdatedName(systemPalette.name)
        }).start()
        cancelCenter.post(name: colorsChanged, object: nil)
        d3.dispose()
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(cancelReads, 1)

        let appearance = SwitchedAppearance(), switched = expectation(description: "switched appearance")
        var switchReads = 0
        let d4 = systemThemeColorsSignal(notificationCenter: NotificationCenter(), application: Platform.headless(appearance: appearance).application, palette: {
            switchReads += 1
            if switchReads == 2 { switched.fulfill() }
            return systemPalette.withUpdatedName(systemPalette.name)
        }).start()
        XCTAssertTrue(appearance.isObserved)
        appearance.effectiveAppearance = .dark
        wait(for: [switched], timeout: 2)
        d4.dispose()
        XCTAssertFalse(appearance.isObserved)

        #if canImport(AppKit)
        if #available(macOS 10.14, *) {
            let previous = NSApp.appearance
            defer { NSApp.appearance = previous }
            NSApp.appearance = NSAppearance(named: .aqua)
            let observed = expectation(description: "appearance")
            var appReads = 0
            let d5 = systemThemeColorsSignal(notificationCenter: NotificationCenter(), application: Platform.current.application, palette: {
                appReads += 1
                if appReads == 2 { observed.fulfill() }
                return systemPalette.withUpdatedName(systemPalette.name)
            }).start()
            NSApp.appearance = NSAppearance(named: .darkAqua)
            wait(for: [observed], timeout: 2)
            d5.dispose()
        }
        #endif
    }

    func testThemeGenerationSnapshotsAndContrast() {
        let sysSettings = ThemePaletteSettings.defaultTheme.withUpdatedPalette(systemPalette)
        let red = systemPalette.withAccentColor(PaletteAccentColor(PlatformColor(0xff0000)))
        let green = systemPalette.withAccentColor(PaletteAccentColor(PlatformColor(0x00ff00)))
        let first = updateTheme(with: sysSettings, resolvedSystemPalette: red)
        let second = updateTheme(with: sysSettings, resolvedSystemPalette: green)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.colors.accent.argb, PlatformColor(0xff0000).argb)
        XCTAssertEqual(second.colors.accent.argb, PlatformColor(0x00ff00).argb)
        XCTAssertEqual(first.inputTheme.accentColor.argb, PlatformColor(0xff0000).argb)
        XCTAssertEqual(second.inputTheme.accentColor.argb, PlatformColor(0x00ff00).argb)

        let nightSettings = ThemePaletteSettings.defaultTheme.withUpdatedPalette(nightAccentPalette)
        XCTAssertEqual(updateTheme(with: nightSettings, resolvedSystemPalette: red), updateTheme(with: nightSettings, resolvedSystemPalette: green))

        let defaultPresentation = updateTheme(with: sysSettings)
        XCTAssertFalse(defaultPresentation.colors === systemPalette)
        XCTAssertEqual(defaultPresentation.colors.accent.argb, systemPalette.accent.argb)
        XCTAssertNotEqual(defaultPresentation.colors.colorSignature, systemPalette.colorSignature)

        if #available(macOS 10.14, *) {
            let snapshot = systemPalette.withUpdatedName(systemPalette.name)
            for key: KeyPath<ColorPalette, PlatformColor> in [\.text, \.grayText, \.grayIcon, \.listGrayText, \.chatReplyTextEnabled, \.chatReplyTextDisabled] {
                XCTAssertEqual(snapshot[keyPath: key].argb, systemPalette[keyPath: key].argb)
            }
            XCTAssertEqual(snapshot.text.alphaComponent, 0.85, accuracy: 0.001)
            XCTAssertEqual(snapshot.grayText.alphaComponent, 0.55, accuracy: 0.001)
            XCTAssertEqual(snapshot.withUpdatedName(snapshot.name), snapshot)
            for candidate: ColorPalette? in [nil, snapshot] {
                let p = updateTheme(with: sysSettings, resolvedSystemPalette: candidate)
                XCTAssertEqual(p.chatList.grayTextColor.argb, systemPalette.grayText.argb)
                XCTAssertEqual(p.search.placeholderColor.argb, systemPalette.grayText.argb)
                XCTAssertEqual(p.inputTheme.grayTextColor.argb, systemPalette.grayText.argb)
            }
        }

        for palette in [whitePalette, darkPalette, dayClassicPalette, nightAccentPalette] {
            let renamed = palette.withUpdatedName("Renamed")
            XCTAssertEqual(renamed.name, "Renamed")
            XCTAssertEqual(renamed.colorSignature, palette.colorSignature)
            XCTAssertEqual(renamed.withUpdatedName(palette.name), palette)
        }
    }
}
