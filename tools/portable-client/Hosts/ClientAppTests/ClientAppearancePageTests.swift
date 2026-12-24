@testable import ClientApp
import Foundation
import LoomCore
import PlatformServices
import TelegramCore
import ThemeSettings
import XCTest

final class ClientAppearancePageTests: XCTestCase {
    private let night = AutoNightThemePreferences.defaultSettings.withUpdatedSystemBased(false).withUpdatedSchedule(nil)

    override func setUp() { Platform.install(Platform.headless()) }

    override func tearDown() {
        Palette.typeface = Palette.system
        Screen.theme = nil
        Screen.colors = nil
    }

    private func dark(_ night: AutoNightThemePreferences, system: Bool = false, hour: Int32 = 12, forced: Bool? = nil) -> Bool {
        let settings = ThemePaletteSettings.defaultTheme
        return ClientAppearance.resolve(settings, night: night, systemDark: system, hour: hour, forced: forced).palette.isDark
    }

    func testTheNightThemeFollowsTheScheduleTheSystemAndTheOption() {
        XCTAssertFalse(dark(night, system: true))
        let system = night.withUpdatedSystemBased(true)
        XCTAssertTrue(dark(system, system: true))
        XCTAssertFalse(dark(system))
        let late = night.withUpdatedSchedule(.timeSensitive(from: 22, to: 9)), noon = night.withUpdatedSchedule(.timeSensitive(from: 9, to: 18))
        XCTAssertEqual([21, 22, 3, 9].map { dark(late, hour: $0) }, [false, true, true, false])
        XCTAssertEqual([8, 9, 17, 18].map { dark(noon, hour: $0) }, [false, true, true, false])
        XCTAssertTrue(dark(night, forced: true))
        XCTAssertFalse(dark(late, hour: 23, forced: false))
    }

    func testTheThemeAndTextSizeApplyAtOnceAndAreKept() throws {
        let sample = try SampleApp(self), appearance = sample.app.appearance
        try sample.open("appearance", "Appearance")
        let page = try XCTUnwrap(sample.page)
        try sample.settle("themes") { page.value("data").fields?["dark"] == false }
        let chat = Screen.theme

        page.send("toggle", ["theme_night_mode"])
        try sample.settle("question") { !sample.dialog.isEmpty }
        XCTAssertFalse(appearance.isDark)
        _ = sample.app.window?.emitted?("answered", ["ok"])
        try sample.settle("dark theme") { page.value("data").fields?["dark"] == true }
        XCTAssertEqual([chat, Screen.theme], ["Day", "Night"])
        XCTAssertFalse(appearance.night.systemBased)

        let old = appearance.shown.fontSize
        page.send("select", ["theme_text_size", 5])
        try sample.settle("text size") { appearance.shown.fontSize != old }
        let size = appearance.shown.fontSize
        XCTAssertEqual(page.value("data").fields?["fontSize"], .double(Double(size)))

        page.send("select", ["theme_font_family"])
        page.send("pickFont", ["serif"])
        try sample.settle("font") { page.value("data").fields?["fontFamily"] == "serif" }

        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets").standardized
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let next = ClientAppearance(manager: sample.app.session.manager, assets: assets, root: folder, forced: nil)
        XCTAssertTrue(next.isDark)
        XCTAssertEqual(next.shown.fontSize, size)
        XCTAssertEqual(next.shown.fontFamily, .serif)
    }
}
