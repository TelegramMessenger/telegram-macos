import ColorPalette
import Foundation
import TelegramTheme
import ThemeSettings
import XCTest

final class NightRuleTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 0)!
    private let night = DefaultTheme(local: .nightAccent, cloud: nil)

    private func isDark(_ schedule: AutoNightSchedule?, hour: Double, systemBased: Bool = false, systemIsDark: Bool = false) -> Bool? {
        AutoNightThemePreferences(schedule: schedule, theme: night, systemBased: systemBased)
            .isDark(at: Date(timeIntervalSince1970: 1_750_464_000 + hour * 3600), systemIsDark: systemIsDark, timeZone: zone)
    }

    func testNightHoursMayPassMidnight() {
        let late = AutoNightSchedule.timeSensitive(from: 22, to: 9), noon = AutoNightSchedule.timeSensitive(from: 12, to: 14)
        XCTAssertEqual([21, 22, 23, 0, 8, 9].map { isDark(late, hour: $0) }, [false, true, true, true, true, false])
        XCTAssertEqual([11, 12, 13, 14].map { isDark(noon, hour: $0) }, [false, true, true, false])
    }

    func testTheSunDecidesAtAPlace() {
        let london = AutoNightSchedule.sunrise(latitude: 51.5, longitude: 0, localizedGeo: nil)
        XCTAssertEqual([1, 12, 23].map { isDark(london, hour: $0) }, [true, false, true])
    }

    func testTheSystemDecidesOnlyWithoutASchedule() {
        XCTAssertNil(isDark(nil, hour: 1, systemIsDark: true))
        XCTAssertEqual(isDark(nil, hour: 12, systemBased: true, systemIsDark: true), true)
        XCTAssertEqual(isDark(nil, hour: 1, systemBased: true), false)
        XCTAssertEqual(isDark(.timeSensitive(from: 12, to: 14), hour: 1, systemBased: true, systemIsDark: true), false)
    }

    func testTheNightThemeReplacesThePaletteOnlyAtNight() {
        let settings = ThemePaletteSettings.defaultTheme
        XCTAssertTrue(settings.applyingNight(true, night).palette.isDark)
        XCTAssertEqual(settings.applyingNight(true, night).palette.name, night.local.palette.name)
        XCTAssertFalse(settings.applyingNight(false, night).palette.isDark)
    }
}
