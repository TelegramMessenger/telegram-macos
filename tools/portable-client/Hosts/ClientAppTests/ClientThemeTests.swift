@testable import ClientApp
import Foundation
import PlatformServices
import XCTest
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

final class ClientThemeTests: XCTestCase {
    private let appearance = Appearance()

    override func setUp() {
        Platform.install(Platform.headless(appearance: appearance))
    }

    override func tearDown() {
        Platform.install(Platform.headless())
    }

    func testTheHeadlessPlatformIsLight() {
        XCTAssertEqual(ClientTheme(explicit: nil, application: Platform.headless().application) { _ in }.name, "Day")
    }

    func testTheThemeFollowsTheSystemLive() {
        var shown: [String] = []
        let theme = ClientTheme(explicit: nil, application: Platform.current.application) { shown.append($0) }
        XCTAssertEqual(theme.name, "Day")
        for look in [.dark, .dark, .light] as [PlatformAppearance] { appearance.effectiveAppearance = look }
        XCTAssertEqual(shown, ["Night", "Day"])
        XCTAssertEqual(theme.name, "Day")
    }

    func testADarkSystemStartsDark() {
        appearance.effectiveAppearance = .dark
        XCTAssertEqual(ClientTheme(explicit: nil, application: Platform.current.application) { _ in XCTFail("nothing changed") }.name, "Night")
    }

    func testTheChosenThemeWins() {
        let theme = ClientTheme(explicit: "Day", application: Platform.current.application) { _ in XCTFail("the theme was chosen") }
        appearance.effectiveAppearance = .dark
        XCTAssertEqual(Platform.current.application.effectiveAppearance, .dark)
        XCTAssertEqual(theme.name, "Day")
    }

    func testTheWindowFollowsTheSystem() throws {
        let sample = try SampleApp(self), day = sample.app.window?.hex("background")
        appearance.effectiveAppearance = .dark
        try sample.settle("night colors") { sample.app.window?.hex("background") != day }
        XCTAssertEqual(Screen.theme, "Night")
        appearance.effectiveAppearance = .light
        try sample.settle("day colors") { sample.app.window?.hex("background") == day }
    }

    func testTheWindowFollowsASystemThatComesLate() throws {
        Platform.install(Platform.headless())
        let sample = try SampleApp(self), day = sample.app.window?.hex("background")
        appearance.effectiveAppearance = .dark
        Platform.install(Platform.headless(appearance: appearance))
        sample.app.followSystem()
        XCTAssertTrue(ClientPresence.followed === sample.app.presence)
        try sample.settle("night colors") { sample.app.window?.hex("background") != day }
        appearance.effectiveAppearance = .light
        try sample.settle("day colors") { sample.app.window?.hex("background") == day }
    }

    func testTheWindowKeepsTheChosenTheme() throws {
        let sample = try SampleApp(self, ["--theme", "Night"]), night = sample.app.window?.hex("background")
        appearance.effectiveAppearance = .dark
        appearance.effectiveAppearance = .light
        sample.app.followSystem()
        try sample.settle("window") { true }
        XCTAssertEqual(sample.app.window?.hex("background"), night)
        XCTAssertEqual(Screen.theme, "Night")
    }

    #if os(Linux) || os(Windows)
    func testTheSystemSettingsReachTheTheme() {
        #if os(Linux)
        let portal = Portal(), darken = { portal.settings = PortalAppearanceSnapshot(colorScheme: 1) }
        Platform.install(linux(portal: portal))
        #else
        let settings = Settings(), darken = settings.darken
        Platform.install(ClientServices.windows(shell: Shell(), displays: Displays(), settings: settings))
        #endif
        let changed = expectation(description: "the theme changed")
        let theme = ClientTheme(explicit: nil, application: Platform.current.application) {
            XCTAssertEqual($0, "Night")
            changed.fulfill()
        }
        XCTAssertEqual(theme.name, "Day")
        darken()
        wait(for: [changed], timeout: 5)
        withExtendedLifetime(theme) {}
    }
    #endif
}

private final class Appearance: PlatformAppearanceSource {
    private var changed: (() -> Void)?
    var effectiveAppearance = PlatformAppearance.light { didSet { changed?() } }

    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation({})
    }
}

#if os(Windows)
private final class Settings: WindowsSettingsSource {
    private var light: UInt32 = 1
    private var changed: (() -> Void)?

    func currentSettings() -> WindowsSystemSettingsSnapshot { WindowsSystemSettingsSnapshot(appsUseLightTheme: light) }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation({})
    }

    func darken() {
        light = 0
        changed?()
    }
}
#endif
