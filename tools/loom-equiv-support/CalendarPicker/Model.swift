import Foundation
import LoomCore
import LoomTelegram

struct FixtureAppearance {
    struct Language {
        var languageCode = "en"
    }
    var language = Language()
}

var appAppearance = FixtureAppearance()

var fixtureNow = Date()

private func setEnvironment(now: Date, locale: Locale, zone: TimeZone) {
    NSTimeZone.default = zone
    appAppearance.language.languageCode = locale.identifier
    fixtureNow = now
}

func calendarLibrary(lowYear: Int, noYear: Bool, future: Bool, limit: Date?, now: Date, locale: Locale, zone: TimeZone) -> LoomLibraries {
    setEnvironment(now: now, locale: locale, zone: zone)
    return pickerDateLibrary(CalendarPickerDates(lowYear: lowYear, canBeNoYear: noYear, onlyFuture: future, limitedBy: limit))
}

func chatCalendarLibrary(now: Date, locale: Locale, zone: TimeZone, clickCount: Int = 0) -> LoomLibraries {
    setEnvironment(now: now, locale: locale, zone: zone)
    let libraries = LoomLibraries([LoomTelegramLibraries.calendarModal, LoomTelegramLibraries.calendarSearch])
    CalendarModalLoomLibrary.implementDateFunctions(in: libraries)
    CalendarSearchLoomLibrary.implementDateFunctions(in: libraries)
    if libraries.function("calendarSearch.clickCount") != nil {
        libraries.implement("calendarSearch.clickCount") { _ in .int(clickCount) }
    } else {
        libraries.implement("calendarSearch.doubleClick") { _ in .bool(clickCount > 1) }
    }
    return libraries
}
