import ColorPalette
import Postbox
import SwiftSignalKit
import TelegramThemeShare
import ThemeSettings
import XCTest

final class LaunchThemeSettingsTests: XCTestCase {
    func testSolarNightUsesLocalClockTimesAcrossBothDaylightSavingChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for (month, day) in [(3, 8), (11, 1), (6, 10)] {
            func date(_ hour: Int, _ minute: Int, _ second: Int = 0) throws -> Date {
                try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second)))
            }
            let sunrise = try date(6, 30, 12)
            let sunset = try date(18, 45, 35)
            for (time, dark) in try [(date(0, 0), true), (date(6, 10), true), (sunrise, true), (date(6, 30, 13), false),
                                     (date(7, 0), false), (date(18, 45, 34), false), (sunset, true), (date(19, 0), true)] {
                XCTAssertEqual(isSolarNight(at: time, sunrise: sunrise, sunset: sunset, timeZone: calendar.timeZone), dark, "\(time)")
            }
        }
    }

    func testSolarNightPreservesIntervalsThatDoNotSpanMidnight() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let sunset = Date(timeIntervalSince1970: 3600)
        let sunrise = Date(timeIntervalSince1970: 7200)
        for second in [3599, 3600, 4500, 7200, 7201] {
            let time = Date(timeIntervalSince1970: TimeInterval(second))
            XCTAssertEqual(isSolarNight(at: time, sunrise: sunrise, sunset: sunset, timeZone: utc), (3600...7200).contains(second))
        }
    }

    func testSolarNightLastsAllDayInThePolarNightAndNeverComesInThePolarDay() {
        let utc = TimeZone(secondsFromGMT: 0)!, noon = Date(timeIntervalSince1970: 43_200)
        for hour in 0 ..< 24 {
            let time = Date(timeIntervalSince1970: TimeInterval(hour) * 3600)
            XCTAssertTrue(isSolarNight(at: time, sunrise: noon, sunset: noon, timeZone: utc), "\(hour)")
            XCTAssertFalse(isSolarNight(at: time, sunrise: noon.addingTimeInterval(-43_200), sunset: noon.addingTimeInterval(43_200), timeZone: utc), "\(hour)")
        }
    }

    func testAutomaticThemesStayIdleWhileDisabledAndCancelPendingTicks() {
        let manual = AutoNightThemePreferences.defaultSettings.withUpdatedSystemBased(false)
        let system = manual.withUpdatedSystemBased(true)
        let scheduled = manual.withUpdatedSchedule(.timeSensitive(from: 22, to: 7))
        let settings = ValuePromise(manual)
        let appearance = ValuePromise(true)
        let clock = ValuePipe<Void>()
        var readers = 0
        var subscriptions = 0
        var timers = 0
        let preferences = Signal<AutoNightThemePreferences, NoError> { subscriber in
            readers += 1
            subscriptions += 1
            let token = settings.get().start(next: subscriber.putNext)
            return ActionDisposable {
                token.dispose()
                readers -= 1
            }
        }
        let ticks = Signal<Void, NoError> { subscriber in
            timers += 1
            let token = clock.signal().start(next: subscriber.putNext)
            return ActionDisposable {
                token.dispose()
                timers -= 1
            }
        }
        var updates: [AutoNightThemePreferences] = []
        let signal = automaticThemeUpdates(preferences: preferences, appearanceChanges: appearance.get(), ticks: ticks)
        let token = signal.start(next: { preference in
            XCTAssertTrue(Thread.isMainThread)
            updates.append(preference)
        })
        appearance.set(true)
        clock.putNext(())
        XCTAssertTrue(updates.isEmpty)
        XCTAssertEqual(timers, 0)
        settings.set(system)
        appearance.set(true)
        clock.putNext(())
        XCTAssertEqual(timers, 1)
        settings.set(scheduled)
        XCTAssertEqual(timers, 1)
        clock.putNext(())
        settings.set(manual)
        XCTAssertEqual(timers, 0)
        clock.putNext(())
        appearance.set(true)
        XCTAssertEqual(readers, 1)
        XCTAssertEqual(subscriptions, 1)
        settings.set(scheduled)
        token.dispose()
        XCTAssertEqual(readers, 0)
        XCTAssertEqual(timers, 0)
        clock.putNext(())
        XCTAssertEqual(updates, [system, system, system, scheduled, scheduled, scheduled])
    }

    func testWaitingForSolarLocationKeepsTheCurrentThemeAndStopsTicks() {
        let manual = AutoNightThemePreferences.defaultSettings.withUpdatedSystemBased(false)
        let scheduled = manual.withUpdatedSchedule(.timeSensitive(from: 22, to: 7))
        let locating = manual.withUpdatedSchedule(.sunrise(latitude: 0, longitude: 0, localizedGeo: nil))
        let equator = manual.withUpdatedSchedule(.sunrise(latitude: 0, longitude: -78, localizedGeo: nil))
        let meridian = manual.withUpdatedSchedule(.sunrise(latitude: 51, longitude: 0, localizedGeo: nil))
        let preferences = ValuePromise(scheduled)
        let appearance = ValuePromise(false)
        let clock = ValuePipe<Void>()
        var activeTimers = 0
        let ticks = Signal<Void, NoError> { subscriber in
            activeTimers += 1
            let token = clock.signal().start(next: subscriber.putNext)
            return ActionDisposable {
                token.dispose()
                activeTimers -= 1
            }
        }
        var updates: [AutoNightThemePreferences] = []
        let disposable = automaticThemeUpdates(preferences: preferences.get(), appearanceChanges: appearance.get(), ticks: ticks).start(next: { updates.append($0) })
        XCTAssertEqual(activeTimers, 1)
        preferences.set(locating)
        XCTAssertEqual(activeTimers, 0)
        clock.putNext(())
        appearance.set(true)
        XCTAssertEqual(updates, [scheduled])
        preferences.set(equator)
        XCTAssertEqual(activeTimers, 1)
        clock.putNext(())
        preferences.set(locating)
        preferences.set(meridian)
        XCTAssertEqual(updates, [scheduled, equator, equator, meridian])
        disposable.dispose()
        XCTAssertEqual(activeTimers, 0)
    }

    func testSystemColorsStartOnDemandAndStayCurrentAcrossSwitches() {
        let fixed = ThemePaletteSettings.defaultTheme.withUpdatedPalette(dayClassicPalette).withUpdatedFontSize(14)
        let system = fixed.withUpdatedPalette(systemPalette)
        let settings = ValuePromise(fixed)
        let scale = ValuePromise<CGFloat>(1)
        let colors = ValuePromise(whitePalette)
        var starts = 0
        var stops = 0
        let snapshots = Signal<ColorPalette, NoError> { subscriber in
            XCTAssertTrue(Thread.isMainThread)
            starts += 1
            let token = colors.get().start(next: subscriber.putNext)
            return ActionDisposable {
                stops += 1
                token.dispose()
            }
        }
        var values: [(ThemePaletteSettings, CGFloat)] = []
        let signal = resolvedThemeInputs(settings: settings.get(), backingScale: scale.get(), systemColors: snapshots)
        let disposable = signal.start(next: { settings, scale in
            XCTAssertTrue(Thread.isMainThread)
            values.append((settings, scale))
        })
        XCTAssertEqual(starts, 0)
        colors.set(darkPalette)
        XCTAssertEqual(values.count, 1)
        settings.set(system)
        settings.set(system.withUpdatedFontSize(16))
        scale.set(2)
        colors.set(whitePalette)
        XCTAssertEqual(starts, 1)
        settings.set(fixed)
        XCTAssertEqual(stops, 0)
        colors.set(nightAccentPalette)
        settings.set(system)
        disposable.dispose()
        colors.set(darkPalette)
        scale.set(1)
        settings.set(fixed)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(values.map { $0.0.palette }, [dayClassicPalette, darkPalette, darkPalette, darkPalette, whitePalette, dayClassicPalette, nightAccentPalette])
        XCTAssertEqual(values.map { $0.0.fontSize }, [14, 14, 16, 16, 16, 14, 14])
        XCTAssertEqual(values.map { $0.1 }, [1, 1, 1, 2, 2, 2, 2])
    }

    func testSwitchingBeforeFirstSystemSnapshotKeepsFixedThemeVisible() {
        let fixed = ThemePaletteSettings.defaultTheme.withUpdatedPalette(whitePalette)
        let system = fixed.withUpdatedPalette(systemPalette)
        let settings = ValuePromise(system)
        let colors = ValuePipe<ColorPalette>()
        let scale = ValuePromise<CGFloat>(1)
        var palettes: [ColorPalette] = []
        let signal = resolvedThemeInputs(settings: settings.get(), backingScale: scale.get(), systemColors: colors.signal())
        let disposable = signal.start(next: { settings, scale in
            XCTAssertEqual(scale, 2)
            palettes.append(settings.palette)
        })
        defer { disposable.dispose() }
        scale.set(2)
        XCTAssertTrue(palettes.isEmpty)
        settings.set(fixed)
        XCTAssertEqual(palettes, [whitePalette])
        colors.putNext(darkPalette)
        XCTAssertEqual(palettes, [whitePalette])
        settings.set(system)
        XCTAssertEqual(palettes, [whitePalette, darkPalette])
        colors.putNext(dayClassicPalette)
        XCTAssertEqual(palettes, [whitePalette, darkPalette, dayClassicPalette])
    }

    func testMatchingReplayReusesPaletteOnceAndReleasesLaunchData() throws {
        var entry = PreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedFontSize(16))
        let replay = try PreferencesEntry(data: Data(Array(XCTUnwrap(entry).data)))
        weak var original: PreferencesEntry?
        original = entry
        var launch: LaunchThemeSettings? = LaunchThemeSettings(entry)
        let palette = try XCTUnwrap(launch?.settings.palette)
        entry = nil
        let first = LaunchThemeSettings.resolve(replay, initial: &launch)
        XCTAssertEqual(first.fontSize, 16)
        XCTAssertIdentical(first.palette, palette)
        XCTAssertNil(launch)
        XCTAssertNil(original)
        let next = LaunchThemeSettings.resolve(replay, initial: &launch)
        XCTAssertEqual(next.fontSize, 16)
        XCTAssertEqual(next.palette, palette)
        XCTAssertFalse(next.palette === palette)
    }

    func testSameLengthChangeSupersedesInitialTheme() throws {
        let original = try XCTUnwrap(PreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedFontSize(14)))
        let changed = try XCTUnwrap(PreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedFontSize(15)))
        XCTAssertEqual(original.data.count, changed.data.count)
        var launch: LaunchThemeSettings? = LaunchThemeSettings(original)
        XCTAssertEqual(LaunchThemeSettings.resolve(changed, initial: &launch).fontSize, 15)
        XCTAssertNil(launch)
        XCTAssertEqual(LaunchThemeSettings.resolve(original, initial: &launch).fontSize, 14)
    }

    func testRemovalMissingValueAndFirstInstallation() throws {
        let entry = try XCTUnwrap(PreferencesEntry(ThemePaletteSettings.defaultTheme.withUpdatedFontSize(18)))
        var launch: LaunchThemeSettings? = LaunchThemeSettings(entry)
        XCTAssertEqual(LaunchThemeSettings.resolve(nil, initial: &launch), .defaultTheme)
        XCTAssertNil(launch)
        launch = LaunchThemeSettings(nil)
        XCTAssertEqual(launch?.settings, .defaultTheme)
        XCTAssertEqual(LaunchThemeSettings.resolve(entry, initial: &launch).fontSize, 18)
        XCTAssertNil(launch)
        launch = LaunchThemeSettings(nil)
        XCTAssertEqual(LaunchThemeSettings.resolve(nil, initial: &launch), .defaultTheme)
        XCTAssertNil(launch)
    }
}
