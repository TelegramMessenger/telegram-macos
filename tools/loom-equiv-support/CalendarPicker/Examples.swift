import Foundation
import LoomCore
@testable import CalendarPickerFixture

func calendarpickerExamples() -> [ScreenExample] {
    let now = Date(timeIntervalSince1970: 1_741_550_400)
    func example(_ name: String, _ month: Value, _ selected: Value, year: Value = 2024, low: Int = 1900,
                 noYear: Bool = false, future: Bool = false, limit: Date? = nil, autoclose: Bool = true,
                 language: String? = nil) -> ScreenExample {
        ScreenExample(name: name, state: ["month": month, "selectedDay": selected, "autoclose": .bool(autoclose)],
                      events: ["key": ["right"], "yearPicked": [year], "hideYear": []]) { log in
            calendarLibrary(lowYear: low, noYear: noYear, future: future, limit: limit, now: now,
                            locale: language.map(Locale.init(identifier:)) ?? log.environment.loomLocale, zone: log.environment.loomTimeZone)
        }
    }
    return [
        example("unknown-month", .null, .null),
        example("one-year", 1_736_942_400, 1_738_324_800, year: 2024, low: 2025),
        example("empty-years", 1_741_550_400, 1_741_550_400, low: 2026),
        example("leap-day-many-years", 1_709_208_000, 1_709_208_000, year: 2023, noYear: true),
        example("future-dst-limit", 1_741_550_400, 1_741_550_400, future: true, limit: now.addingTimeInterval(86400)),
        example("today-selected-utc", 1_740_787_200, 1_741_478_400),
        example("today-selected-pacific", 1_740_816_000, 1_741_507_200),
        example("future-last-month", 1_773_086_400, 1_773_086_400, future: true),
        example("hidden-year-rtl", -62_035_214_400, -62_035_214_400, year: 1, noYear: true, language: "ar"),
        example("embedded-clamped", 1_735_473_600, 1_735_646_400, year: 2025, limit: now, autoclose: false, language: "fi"),
    ]
}

func calendarmodalExamples() -> [ScreenExample] {
    let now = Date(timeIntervalSince1970: 1_741_550_400)
    func example(_ name: String, month: Value, selecting: Bool = false) -> ScreenExample {
        var state: [String: Value] = ["month": month, "selectedDay": month, "selecting": .bool(selecting)]
        if selecting { state["start"] = month }
        return ScreenExample(name: name, state: state, functions: ["calendarModal.previews": [:], "calendarModal.canSelect": true],
                             events: ["yearPicked": [2013], "key": ["right"]]) { log in
            chatCalendarLibrary(now: now, locale: log.environment.loomLocale, zone: log.environment.loomTimeZone)
        }
    }
    return [
        example("absent", month: .null),
        example("lower-bound", month: 1_357_041_600),
        example("four-week-february", month: 1_612_180_800),
        example("dst-six-weeks", month: 1_741_550_400, selecting: true),
    ]
}

func calendarsearchExamples() -> [ScreenExample] {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!
    func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    func timestamp(_ date: Date) -> Value { .int(Int(date.timeIntervalSince1970)) }

    let today = date(2025, 3, 10)
    func example(_ name: String, requested: Date? = nil, now: Date? = nil, language: String? = nil,
                 clicks: Int = 0, previews: Value = [:], state: [String: Value] = [:], events: [String: [Value]] = [:]) -> ScreenExample {
        let now = now ?? today
        let initial: (() -> [String: Value])? = requested.map { requested in
            { CalendarSearchLoomLibrary.initialState(current: requested, now: now) }
        }
        return ScreenExample(name: name, state: state, functions: ["calendarModal.previews": previews], events: events,
                             presentationFunctions: ["calendarSearch.month", "calendarSearch.monthMenu", "calendarSearch.monthMenuData",
                                                     "calendarSearch.doubleClick", "calendarSearch.clickCount"],
                             observedSlots: ["transitionDirection"], makeInitialState: initial) { log in
            chatCalendarLibrary(now: now, locale: language.map(Locale.init(identifier:)) ?? log.environment.loomLocale,
                                zone: log.environment.loomTimeZone, clickCount: clicks)
        }
    }

    let previewDates = [date(2025, 3, 9, hour: 0), date(2025, 3, 9, hour: 8),
                        date(2025, 3, 10, hour: 0), date(2025, 3, 10, hour: 7),
                        date(2025, 3, 11, hour: 0), date(2025, 3, 11, hour: 7)]
    let previews: Value = .record(Dictionary(uniqueKeysWithValues: previewDates.map { (timestamp($0).text, .string("preview:" + timestamp($0).text)) }))

    return [
        example("absent", events: ["key": ["up"], "monthPicked": [.null]]),
        example("unknown-month", state: ["month": "unknown"], events: ["key": ["right"]]),
        example("empty-month-menu", requested: date(2012, 12, 1), now: date(2012, 12, 31)),
        example("one-year-one-month", requested: date(2012, 12, 1), now: date(2013, 1, 15), events: ["key": ["left"]]),
        example("first-month-many-years", requested: date(2012, 12, 31), events: ["key": ["right"], "monthPicked": [timestamp(date(2015, 2, 1, hour: 8))]]),
        example("four-week-february", requested: date(2021, 2, 12), clicks: 1, events: ["key": ["return"]]),
        example("leap-day-long-month-name", requested: date(2024, 2, 29), language: "fi", clicks: 2),
        example("dst-rtl-today-selected-and-previews", requested: date(2025, 4, 1), language: "ar", clicks: 3, previews: previews,
                events: ["key": ["right"], "monthPicked": [timestamp(date(2025, 2, 1, hour: 8))]]),
        example("six-week-month", requested: date(2025, 3, 1), events: ["monthPicked": [.null], "pickDay": [.null]]),
    ]
}
