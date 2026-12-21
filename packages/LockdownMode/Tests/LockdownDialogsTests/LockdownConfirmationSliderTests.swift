import AppKit
import ColorPalette
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import Colors
import XCTest
@testable import LockdownDialogs

final class LockdownConfirmationSliderTests: XCTestCase {
    override func tearDown() {
        LoomScreenRegistry.unregister("alerts.lockdown_confirm")
        LockdownConfirmationEntry.handler = nil
        super.tearDown()
    }

    func testRegisterPopulatesLockdownConfirmationScreenAndHandler() throws {
        LockdownDialogsLoomScreens.register(bundle: AlertsLoomScreens.loomBundle)
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("alerts.lockdown_confirm"))
        XCTAssertEqual(entry.id, "alerts.lockdown_confirm")
        XCTAssertEqual(entry.access, .app)
        XCTAssertFalse(entry.requiresAccount)
        guard case let .bundled(bundledId, bundle) = entry.source else {
            XCTFail("alerts.lockdown_confirm must be bundled")
            return
        }
        XCTAssertEqual(bundledId, "alerts.lockdown_confirm")
        XCTAssertNotNil(bundle.url(forResource: "alerts.lockdown_confirm", withExtension: "loomb", subdirectory: "Loom"))
        XCTAssertNotNil(LockdownConfirmationEntry.handler)
    }

    func testThumbInkMatchesTheLegacyHSBBlend() throws {
        AlertsTestTheme.installIfNeeded()
        let loom = LoomTheme(colors: ["accent": theme.colors.accent.cgColor, "redUI": theme.colors.redUI.cgColor], isDark: false)
        let start = try XCTUnwrap(theme.colors.accent.usingColorSpace(.sRGB))
        let end = try XCTUnwrap(theme.colors.redUI.usingColorSpace(.sRGB))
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

    func testSlideWithoutAWindowLandsAtOnce() {
        AlertsTestTheme.installIfNeeded()
        let slider = ConfirmationSlider()
        var landed = 0
        slider.slide(to: 1, duration: 0.3) { landed += 1 }
        XCTAssertEqual(landed, 1)
        slider.slide(to: 0.25, duration: 0) { landed += 1 }
        XCTAssertEqual(landed, 2)
        XCTAssertNil(slider.releaseCenter)
    }

    func testDocumentFollowsTheDisplayedProgressEveryFrame() throws {
        AlertsTestTheme.installIfNeeded()
        LockdownDialogsLoomScreens.register(bundle: AlertsLoomScreens.loomBundle)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = LockdownConfirmationLoomLibrary.make(title: "Title", information: "Information", action: "Turn On") { _ in }
        let modal = try XCTUnwrap(LoomScreens.modal("alerts.lockdown_confirm", environment: environment, native: ["screen": screen]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.addSubview(modal.view)
        let view = try XCTUnwrap(modal.screen.loomView)
        view.updateNow()
        XCTAssertNotNil(view.element(id: "slider"))
        let frames = 600
        let start = CACurrentMediaTime()
        for frame in 0..<frames {
            _ = view.handle("sliderShown", [.double(Double(frame % 120) / 120)])
            view.updateNow()
        }
        let perFrame = (CACurrentMediaTime() - start) / Double(frames) * 1_000_000
        print("lockdown slider document update per frame: \(Int(perFrame)) us")
        XCTAssertEqual(view.runtime.value(of: "shown"), .double(Double((frames - 1) % 120) / 120))
    }
}

enum AlertsTestTheme {
    static func installIfNeeded() {
        _ = NSApplication.shared
        guard !(presentation is TelegramPresentationTheme) else { return }
        let image = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            (image.copy() as? NSImage)?.setName(name)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { setDefaultTheme(for: $0) },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        let fixture = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init())
        telegramUpdateTheme(fixture, animated: false)
    }
}
