import XCTest
import PlatformServices
@testable import PlatformWindows

private final class FakeWindowsSettingsSource: WindowsSettingsSource {
    var snapshot: WindowsSystemSettingsSnapshot
    private var handler: (() -> Void)?
    private(set) var cancelledCount = 0

    init(_ snapshot: WindowsSystemSettingsSnapshot = WindowsSystemSettingsSnapshot()) {
        self.snapshot = snapshot
    }

    func currentSettings() -> WindowsSystemSettingsSnapshot {
        snapshot
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        self.handler = handler
        return PlatformBlockObservation { [weak self] in
            self?.handler = nil
            self?.cancelledCount += 1
        }
    }

    func emitChange() {
        handler?()
    }
}

final class WindowsAppearanceTests: XCTestCase {
    func testDefaultsWhenSettingsAreMissingOrInvalid() {
        let missing = WindowsAppearanceState(WindowsSystemSettingsSnapshot())
        XCTAssertEqual(missing.effectiveAppearance, .light)
        XCTAssertNil(missing.accentColor)
        XCTAssertFalse(missing.reduceMotion)
        XCTAssertFalse(missing.reduceTransparency)

        let invalid = WindowsAppearanceState(WindowsSystemSettingsSnapshot(
            appsUseLightTheme: 2,
            accentColorABGR: 0x00112233,
            colorizationColorARGB: 0x00445566,
            clientAreaAnimation: true,
            enableTransparency: 7
        ))
        XCTAssertEqual(invalid.effectiveAppearance, .light)
        XCTAssertNil(invalid.accentColor)
        XCTAssertFalse(invalid.reduceMotion)
        XCTAssertFalse(invalid.reduceTransparency)
    }

    func testAccentColorDecodingAndFallback() {
        let abgr = WindowsColorChannels(abgr: 0xffcc6633)
        XCTAssertEqual(abgr, WindowsColorChannels(
            red: Double(0x33) / 255.0,
            green: Double(0x66) / 255.0,
            blue: Double(0xcc) / 255.0,
            alpha: 1.0
        ))

        let argb = WindowsColorChannels(argb: 0x803366cc)
        XCTAssertEqual(argb, WindowsColorChannels(
            red: Double(0x33) / 255.0,
            green: Double(0x66) / 255.0,
            blue: Double(0xcc) / 255.0,
            alpha: Double(0x80) / 255.0
        ))

        let fallback = WindowsAppearanceState(WindowsSystemSettingsSnapshot(
            appsUseLightTheme: 0,
            accentColorABGR: 0x00ff0000,
            colorizationColorARGB: 0xff102030,
            clientAreaAnimation: false,
            enableTransparency: 0
        ))
        XCTAssertEqual(fallback.effectiveAppearance, .dark)
        XCTAssertEqual(fallback.accentColor, WindowsColorChannels(argb: 0xff102030))
        XCTAssertTrue(fallback.reduceMotion)
        XCTAssertTrue(fallback.reduceTransparency)
    }

    func testIndependentDeduplicatedNotificationsAndCancellation() {
        let source = FakeWindowsSettingsSource(WindowsSystemSettingsSnapshot(
            appsUseLightTheme: 1,
            accentColorABGR: 0xffd47800,
            clientAreaAnimation: true,
            enableTransparency: 1
        ))
        let center = WindowsAppearanceCenter(source: source, deliver: { $0() })
        var appearanceCalls = 0
        var displayCalls = 0
        var secondAppearanceCalls = 0
        var secondToken: PlatformObservation?

        let appearanceToken = center.observeAppearance {
            appearanceCalls += 1
            secondToken?.cancel()
        }
        secondToken = center.observeAppearance {
            secondAppearanceCalls += 1
        }
        let displayToken = center.observeDisplayOptions {
            displayCalls += 1
        }

        source.emitChange()
        XCTAssertEqual(appearanceCalls, 0)
        XCTAssertEqual(displayCalls, 0)

        source.snapshot.appsUseLightTheme = 0
        source.emitChange()
        source.emitChange()
        XCTAssertEqual(center.effectiveAppearance, .dark)
        XCTAssertEqual(appearanceCalls, 1)
        XCTAssertEqual(secondAppearanceCalls, 0)
        XCTAssertEqual(displayCalls, 0)

        source.snapshot.clientAreaAnimation = false
        source.emitChange()
        source.emitChange()
        XCTAssertTrue(center.reduceMotion)
        XCTAssertEqual(appearanceCalls, 1)
        XCTAssertEqual(displayCalls, 1)

        source.snapshot.enableTransparency = 0
        source.emitChange()
        XCTAssertTrue(center.reduceTransparency)
        XCTAssertEqual(displayCalls, 2)

        appearanceToken.cancel()
        displayToken.cancel()

        source.snapshot.accentColorABGR = 0xff0000ff
        source.snapshot.clientAreaAnimation = true
        source.emitChange()
        XCTAssertEqual(appearanceCalls, 1)
        XCTAssertEqual(displayCalls, 2)
    }

    func testDeinitCancelsSourceObservation() {
        let source = FakeWindowsSettingsSource()
        var center: WindowsAppearanceCenter? = WindowsAppearanceCenter(source: source, deliver: { $0() })
        XCTAssertEqual(center?.effectiveAppearance, .light)
        center = nil
        XCTAssertEqual(source.cancelledCount, 1)
    }
}
