import ColorPalette
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SceneEffects
import SwiftSignalKit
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
        StartTheme.install { .standart }
        let window = PortableWindow(size: CGSize(width: 40, height: 30)), usual = TelegramThemeHooks.prepareChange, themes = ValuePipe<(ThemePaletteSettings, CGFloat)>()
        var changes: [Change] = []
        TelegramThemeHooks.prepareChange = { changed, animated, dark, bubbled in
            XCTAssertTrue(changed === window)
            XCTAssertEqual(LoomAppearance.isChanging, animated)
            changes.append(Change(animated: animated, dark: dark, bubbled: bubbled))
            return nil
        }
        let following = StartTheme.follow(themes.signal(), in: window)
        defer {
            following.dispose()
            TelegramThemeHooks.prepareChange = usual
        }
        let day = ThemePaletteSettings.defaultTheme.withUpdatedPalette(dayClassicPalette).withUpdatedBubbled(false), night = day.withUpdatedPalette(nightAccentPalette)
        for settings in [day, day, day.withUpdatedFontSize(15), night.withUpdatedFontSize(15), night.withUpdatedFontSize(15).withUpdatedBubbled(true)] {
            themes.putNext((settings, 2))
        }
        XCTAssertEqual(changes, [Change(animated: false, dark: false, bubbled: nil), Change(animated: false, dark: false, bubbled: nil), Change(animated: false, dark: false, bubbled: nil),
                                 Change(animated: true, dark: true, bubbled: nil), Change(animated: true, dark: true, bubbled: true)])
        XCTAssertEqual(window.root.background, nightAccentPalette.background.cgColor)
        XCTAssertEqual(theme.scaleFactor, 2)
    }

    func testTheSignInPageDissolvesOnceTheAccountIsShown() throws {
        guard ProcessInfo.processInfo.environment["TELEGRAM_TEST_ALONE"] != nil else { return try runAlone("testTheSignInPageDissolvesOnceTheAccountIsShown") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        Platform.install(Platform.headless())
        LoomView.makeSurface = { EmptySurface($0) }
        LoomPictureBackends.current = BlankInkBackend()
        let start = try TelegramStart(folder: folder, size: TelegramStart.size, warn: { _ in }), covers = { start.window.root.layer?.sublayers?.count ?? 0 }
        Self.started = start
        start.start(sample: folder.path)
        XCTAssertTrue(Self.wait { covers() == 1 })
        XCTAssertTrue(Self.wait { StartContext.current != nil })
        let shown = expectation(description: "The account is shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: shown.fulfill)
        wait(for: [shown], timeout: 30)
        XCTAssertTrue(ThemeDissolve.cancel(in: start.window))
        XCTAssertEqual(covers(), 0)
    }
}
