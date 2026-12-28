import AccountTestSupport
import AppWiring
import ColorPalette
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import ThemeTestSupport
import XCTest
@testable import TelegramStart

private final class EmptySurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    let session: LoomLayoutSession
    var inputCaptureHint: String?

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust)
    }

    func wear(_ theme: LoomTheme) {}
    func picture(in area: CGRect, scale: CGFloat) -> LoomPixelImage? { nil }
}

final class StartThemeTests: XCTestCase {
    private static var started: TelegramStart?

    private struct Change: Equatable {
        let animated: Bool, dark: Bool, bubbled: Bool?
    }

    func testTheWindowOfTheAppAnimatesANewLookButNotTheFirstOneOrASize() {
        StartTheme.install()
        let window = PortableWindow(size: CGSize(width: 40, height: 30)), usual = TelegramThemeHooks.prepareChange
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("theme-" + UUID().uuidString)
        let manager = OfflineAccount.manager(at: folder.path, folder: nil, isTemporary: true, useCaches: false)
        var changes: [Change] = []
        TelegramThemeHooks.prepareChange = { changed, animated, dark, bubbled in
            XCTAssertTrue(changed === window)
            XCTAssertEqual(LoomAppearance.isChanging, animated)
            changes.append(Change(animated: animated, dark: dark, bubbled: bubbled))
            return nil
        }
        func set(_ change: @escaping (ThemePaletteSettings) -> ThemePaletteSettings) {
            var isSet = false
            _ = (updateThemeInteractivetly(accountManager: manager, f: change) |> deliverOnMainQueue).start(completed: { isSet = true })
            XCTAssertTrue(wait { isSet })
        }
        set { $0.withUpdatedPalette(dayClassicPalette).withUpdatedBubbled(false) }
        let following = AppTheme.follow(manager, launch: .read(manager, systemIsDark: false), scale: .single(2)) { $0(window) }
        defer {
            try? FileManager.default.removeItem(at: folder)
            following.dispose()
            TelegramThemeHooks.prepareChange = usual
        }
        let changed: [(ThemePaletteSettings) -> ThemePaletteSettings] = [{ $0 }, { $0.withUpdatedFontSize(15) }, { $0.withUpdatedPalette(nightAccentPalette) }, { $0.withUpdatedBubbled(true) }]
        for (count, change) in zip(1..., changed) {
            set(change)
            XCTAssertTrue(wait { changes.count == count })
        }
        XCTAssertEqual(changes, [Change(animated: false, dark: false, bubbled: nil), Change(animated: false, dark: false, bubbled: nil), Change(animated: true, dark: true, bubbled: nil),
                                 Change(animated: true, dark: true, bubbled: true)])
        XCTAssertEqual(window.root.background, nightAccentPalette.background.cgColor)
        XCTAssertEqual(theme.scaleFactor, 2)
        XCTAssertEqual([nil, true, nil, false, nil, true].map { LaunchThemeSettings.read(manager, systemIsDark: $0).settings.palette.isDark }, [true, true, true, false, false, true])
        _ = updateAutoNightSettingsInteractively(accountManager: manager) { $0.withUpdatedSystemBased(false) }.start()
        XCTAssertTrue(LaunchThemeSettings.read(manager, systemIsDark: false).settings.palette.isDark)
    }

    func testPicturesTurnGreyWithTheMonochromeSwitch() throws {
        StartTheme.install()
        defer { ContentFilter.current = .none }
        var red = LoomPictureDrawing(size: CGSize(width: 1, height: 1), space: LoomRasterSpace.sRGB), shown: [[UInt8]] = []
        red.fill(red.bounds, PlatformColor(0xff0000).cgColor)
        for filter in [ContentFilter.none, .monochrome] {
            ContentFilter.current = filter
            var copy = LoomPictureDrawing(size: red.bounds.size, space: LoomRasterSpace.sRGB)
            copy.draw(try XCTUnwrap(red.render()?.displayImage(content: true)), in: copy.bounds)
            _ = copy.image { pixels, _, _, _ in shown.append(Array(pixels.prefix(4))) }
        }
        XCTAssertEqual(shown, [[0, 0, 255, 255], [76, 76, 76, 255]])
    }

    func testTheSignInPageDissolvesOnceTheAccountIsShown() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testTheSignInPageDissolvesOnceTheAccountIsShown") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        Platform.install(Platform.headless())
        LoomView.makeSurface = { EmptySurface($0) }
        LoomPictureBackends.current = BlankInkBackend()
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, isDark: true, warn: { _ in }), covers = { start.window.root.layer?.sublayers?.count ?? 0 }
        Self.started = start
        XCTAssertEqual(start.window.root.background, nightAccentPalette.background.cgColor)
        start.start(sample: folder.path)
        XCTAssertTrue(wait { covers() == 1 })
        XCTAssertTrue(wait { StartContext.current != nil })
        let shown = expectation(description: "The account is shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shown.fulfill() }
        wait(for: [shown], timeout: 30)
        XCTAssertTrue(ThemeDissolve.cancel(in: start.window))
        XCTAssertEqual(covers(), 0)
    }
}
