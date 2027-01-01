import AppKit
import ColorPalette
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import Colors
import UITestSupport
import XCTest
@testable import LockdownDialogs
@testable import LockdownMode

final class LockdownConfirmationSliderTests: XCTestCase {
    func testThumbInkMatchesTheLegacyHSBBlend() throws {
        _ = TestTheme.systemGlassOnce
        let loom = LoomTheme(colors: ["accent": theme.colors.accent.cgColor, "redUI": theme.colors.redUI.cgColor], isDark: false)
        let start = try XCTUnwrap(theme.colors.accent.nsColor.usingColorSpace(.sRGB))
        let end = try XCTUnwrap(theme.colors.redUI.nsColor.usingColorSpace(.sRGB))
        for fraction in [0.1, 0.37, 0.5, 0.9] as [CGFloat] {
            var hue = end.hueComponent - start.hueComponent
            if hue > 0.5 { hue -= 1 }
            if hue < -0.5 { hue += 1 }
            let legacy = NSColor(calibratedHue: (start.hueComponent + hue * fraction + 1).truncatingRemainder(dividingBy: 1),
                saturation: start.saturationComponent + (end.saturationComponent - start.saturationComponent) * fraction,
                brightness: start.brightnessComponent + (end.brightnessComponent - start.brightnessComponent) * fraction, alpha: 1).cgColor
            let ink = try XCTUnwrap(loom.colorOrNil(ColorRef.mixedGenericRGB(.token("accent"), .token("redUI"), Double(fraction), hsb: true)))
            XCTAssertEqual(ink.colorSpace?.name, legacy.colorSpace?.name)
            for (a, b) in zip(try XCTUnwrap(ink.components), try XCTUnwrap(legacy.components)) {
                XCTAssertEqual(a, b, accuracy: 0.000001)
            }
        }
    }

    func testTheDocumentHostsTheSliderMetalLayersByName() throws {
        let slider = ConfirmationSlider()
        let particles = try XCTUnwrap(slider.layer(for: "lockdownConfirm:particles"))
        XCTAssertTrue(particles.layer.sublayers?.first is CAMetalLayer)
        XCTAssertTrue(slider.layer(for: "lockdownConfirm:ash")?.layer is CAMetalLayer)
        XCTAssertNotNil(slider.layer(for: "lockdownConfirm:lock"))
        XCTAssertNil(slider.layer(for: "lockdownConfirm:warning"))
    }

    func testLockdownModeTurnsOffOnlyAfterItsConfirmation() throws {
        _ = TestTheme.systemGlassOnce
        let suite = "LockdownDialogsTests-\(UUID().uuidString)", stored = LockdownMode.defaults
        LockdownMode.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { LockdownMode.defaults.removePersistentDomain(forName: suite); LockdownMode.defaults = stored }
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { LoomModals.closeAll(in: window); window.close() }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } })
        LockdownMode.isEnabled = true
        for confirmed in [false, true] {
            disableLockdownMode(for: window, title: "Title", information: "Information", action: "Turn Off")
            let modal = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
            let session = try XCTUnwrap(modal.screen.host(LockdownConfirmationSession.self))
            modal.screen.platformView?.updateNow()
            let caption = try XCTUnwrap(session.slider.caption)
            XCTAssertEqual(caption.rect.midX, 165, accuracy: 1)
            XCTAssertEqual(caption.rect.midY, 23, accuracy: 1)
            session.finish(.bool(confirmed))
            XCTAssertEqual(LockdownMode.isEnabled, !confirmed)
        }
    }
}
