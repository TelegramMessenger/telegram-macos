import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CalendarPickerFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "opens on the month of the current date with that day selected, six Monday-first week rows and localized weekday titles",
        "the back and next arrows and the arrow keys step months only within the allowed range (lowYear to now, or a year ahead for future-only)",
        "the month title opens the year menu (with a no-year item for birthdays); choosing a year keeps the day, clamped to the month length and to today or the limit",
        "the birthday editor can hide the year from outside",
        "future-only and limited pickers enable only the allowed days",
        "picking a day returns it once and closes the popover when autoclose is on; dismissing returns nothing",
        "the embedded birthday picker stays open after a pick, keeps the highlight and reports the chosen date",
    ]

    private static let legacyBehaviors = [
        "Opens at the supplied date, marks the selection and today, and lays out six Monday-first weeks.",
        "Previous and Next move one month, animate in the direction of travel, and stop at the allowed months.",
        "Left and Right request the same month steps and unrelated keys pass through.",
        "Click, right-click and long press open the descending year menu; dismissal or an invalid choice preserves the date.",
        "Selecting a year keeps the preferred day or uses the date capability's month-end or today clamp.",
        "Birthdays offer the no-year choice; hiding the year externally uses the selected month and preserves leap day.",
        "The future-only picker omits the year menu, disables past days and honors the caller's day limit.",
        "A date pick updates the selection and returns the local day once; dismissing returns nothing.",
        "The embedded birthday picker updates the selection without closing and restores its highlight when revisiting the month.",
    ]

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Fixture {
        let past = 100
        let current = 200
        let future = 300
        let hidden = 400
        let years: Value = .list((1900...2026).reversed().map { ["title": .string(String($0)), "id": .int($0)] })
        var birthdayYears: Value { .list([["title": "—", "id": 4]] + (years.asList ?? [])) }
        var calls: [Call] = []
        var constrained = false
        var birthday = false

        func month(_ value: Value) -> Value {
            guard let month = value.asInt else { return .null }
            let year = month == hidden ? 4 : month == past ? 1900 : 2026
            return [
                "start": .int(month), "year": .int(year), "monthNumber": .int(month == past ? 1 : 2),
                "monthName": "February", "yearName": .string(String(year)), "weekday": .int(month == past ? 2 : 4),
                "previousMonth": .int(month == future ? current : past), "nextMonth": .int(month == past ? current : future),
                "currentMonth": .int(current), "currentYear": 2026, "today": .int(current + 12),
                "nextYearMonth": .int(future), "nextYearDay": .int(future + 12),
                "limit": constrained ? .int(current + 19) : .null,
                "lowYear": 1900, "noYear": 4, "canBeNoYear": .bool(birthday), "onlyFuture": .bool(constrained),
                "symbols": ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
                "days": .list((1...30).map { ["date": .int(month + $0), "title": .string("Day \($0)")] }),
            ]
        }
    }

    private func screen(_ fixture: Fixture, month: Int? = nil, selectedDay: Int? = nil, autoclose: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("CalendarUI/Sources/CalendarUI/Loom/calendar.picker.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("calendarPicker.month") { fixture.month($0[0]) }
        libraries.implement("calendarPicker.changeYear") { args in
            fixture.calls.append(Call("calendarPicker.changeYear", args))
            let candidate: Value
            switch args[2].asInt {
            case 1900: candidate = ["month": .int(fixture.past), "day": .int(fixture.past + 28)]
            case 2026: candidate = ["month": .int(fixture.current), "day": .int(fixture.current + 12)]
            case 4 where fixture.birthday, nil where fixture.birthday: candidate = ["month": .int(fixture.hidden), "day": .int(fixture.hidden + 29)]
            default: return .null
            }
            return ["candidate": candidate, "dayNumber": 1, "lastDayNumber": 31, "today": ["day": .int(fixture.current + 12), "month": .int(fixture.current)],
                    "year": args[2].asInt.map(Value.int) ?? 4, "noYear": 4, "lowYear": 1900, "currentYear": 2026,
                    "canBeNoYear": .bool(fixture.birthday), "onlyFuture": .bool(fixture.constrained)]
        }
        for name in ["ui.menu", "ui.done", "ui.pass"] {
            libraries.implementAction(name) { args, _ in fixture.calls.append(Call(name, args)) }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary))
        let environment = DefaultEnvironment(strings: ["Date.Today": "Today", "VoiceOver.Common.Selected": "Selected"])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: [
            "month": .int(month ?? fixture.current),
            "selectedDay": .int(selectedDay ?? fixture.current + 7),
            "autoclose": .bool(autoclose),
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap(elements)
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        return elements(runtime.root).first { $0.style.id == id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id), on: element)
    }

    func testInitialSelectionAndSixMondayFirstRows() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.current))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(fixture.current + 7))
        XCTAssertEqual(elements(runtime.root).compactMap(\.style.text).filter { $0.count == 3 }, ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"])
        XCTAssertNotNil(row(runtime, "week.5"))
        XCTAssertNil(row(runtime, "week.6"))
        XCTAssertEqual(row(runtime, "day.7")?.style.accessibilityValue, "Selected")
        XCTAssertEqual(row(runtime, "day.12")?.style.accessibilityValue, "Today")
        XCTAssertEqual(row(runtime, "day.13")?.style.disabled, true)
    }

    func testMonthButtonsAndKeyEventsRespectBounds() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        XCTAssertEqual(row(runtime, "next")?.style.disabled, true)
        try tap(runtime, "previous")
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.past))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromLeft"))
        XCTAssertEqual(row(runtime, "previous")?.style.disabled, true)
        runtime.handle("key", ["left", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.past))
        try tap(runtime, "next")
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.current))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromRight"))
        runtime.handle("key", ["left", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.past))
        runtime.handle("key", ["right", ["option"]])
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.current))
        runtime.handle("key", ["delete"])
        XCTAssertEqual(fixture.calls, [Call("ui.pass")])
    }

    func testYearMenuDismissalInvalidChoiceAndClamps() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, selectedDay: fixture.current + 29)
        try tap(runtime, "year")
        XCTAssertEqual(fixture.calls, [Call("ui.menu", ["yearPicked", fixture.years])])
        XCTAssertEqual(runtime.value(of: "chosenDay"), .null)
        runtime.handle("yearPicked", [])
        XCTAssertEqual(fixture.calls, [Call("ui.menu", ["yearPicked", fixture.years])])
        runtime.handle("yearPicked", [1899])
        XCTAssertEqual(fixture.calls.last, Call("calendarPicker.changeYear", [.int(fixture.current), .int(fixture.current + 29), 1899]))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(fixture.current + 29))
        try tap(runtime, "year", menu: true)
        XCTAssertEqual(fixture.calls.last, Call("ui.menu", ["yearPicked", fixture.years]))
        let title = try XCTUnwrap(row(runtime, "year"))
        let longPress = try XCTUnwrap(title.style.onLongPress)
        runtime.perform(action: longPress, on: title)
        XCTAssertEqual(fixture.calls.filter { $0.name == "ui.menu" }.count, 3)
        runtime.handle("yearPicked", [1900])
        XCTAssertEqual(fixture.calls.last, Call("calendarPicker.changeYear", [.int(fixture.current), .int(fixture.current + 29), 1900]))
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.past))
        XCTAssertEqual(runtime.value(of: "chosenDay"), .int(fixture.past + 28))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromRight"))
        runtime.handle("yearPicked", [2026])
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.current))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(fixture.current + 12))
    }

    func testBirthdayMenuAndExternalHideYear() throws {
        let fixture = Fixture()
        fixture.birthday = true
        let menuRuntime = try screen(fixture, selectedDay: fixture.current + 29)
        try tap(menuRuntime, "year")
        XCTAssertEqual(fixture.calls.last, Call("ui.menu", ["yearPicked", fixture.birthdayYears]))
        menuRuntime.handle("yearPicked", [4])
        XCTAssertEqual(fixture.calls.last, Call("calendarPicker.changeYear", [.int(fixture.current), .int(fixture.current + 29), 4]))
        XCTAssertEqual(menuRuntime.value(of: "month"), .int(fixture.hidden))
        XCTAssertEqual(menuRuntime.value(of: "selectedDay"), .int(fixture.hidden + 29))

        let embedded = try screen(fixture, selectedDay: fixture.current + 29, autoclose: false)
        try tap(embedded, "previous")
        embedded.handle("hideYear")
        XCTAssertEqual(fixture.calls.last, Call("calendarPicker.changeYear", [.int(fixture.current + 29), .int(fixture.current + 29), .null]))
        XCTAssertEqual(embedded.value(of: "month"), .int(fixture.hidden))
        XCTAssertEqual(embedded.value(of: "chosenDay"), .int(fixture.hidden + 29))
        XCTAssertEqual(embedded.value(of: "transitionDirection"), .string(""))
        XCTAssertFalse(fixture.calls.contains { $0.name == "ui.done" })
    }

    func testFutureAndLimitedDatesOnlyReturnEnabledDays() throws {
        let fixture = Fixture()
        fixture.constrained = true
        let runtime = try screen(fixture)
        XCTAssertNil(row(runtime, "year"))
        XCTAssertNotNil(row(runtime, "monthTitle"))
        XCTAssertEqual(row(runtime, "previous")?.style.disabled, true)
        XCTAssertEqual(row(runtime, "next")?.style.disabled, false)
        XCTAssertEqual(row(runtime, "day.11")?.style.disabled, true)
        XCTAssertEqual(row(runtime, "day.20")?.style.disabled, true)
        try tap(runtime, "day.11")
        try tap(runtime, "day.20")
        XCTAssertTrue(fixture.calls.isEmpty)
        try tap(runtime, "next")
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.future))
        XCTAssertEqual(row(runtime, "next")?.style.disabled, true)
        XCTAssertEqual(row(runtime, "day.1")?.style.disabled, true)
        try tap(runtime, "previous")
        try tap(runtime, "day.19")
        XCTAssertEqual(runtime.value(of: "chosenDay"), .int(fixture.current + 19))
        XCTAssertEqual(fixture.calls, [Call("ui.done", [.int(fixture.current + 19)])])
    }

    func testAutocloseReturnsOnceAndDismissalHasNoResult() throws {
        let fixture = Fixture()
        let dismissed = try screen(fixture)
        XCTAssertFalse(dismissed.handle("close"))
        XCTAssertTrue(fixture.calls.isEmpty)

        let runtime = try screen(fixture)
        try tap(runtime, "day.8")
        XCTAssertEqual(runtime.value(of: "finished"), true)
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(fixture.current + 8))
        try tap(runtime, "day.9")
        runtime.handle("key", ["left", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(fixture.current))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(fixture.current + 8))
        XCTAssertEqual(fixture.calls, [Call("ui.done", [.int(fixture.current + 8)])])
    }

    func testEmbeddedSelectionStaysOpenAndRestoresHighlight() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, autoclose: false)
        try tap(runtime, "day.7")
        XCTAssertEqual(runtime.value(of: "chosenDay"), .int(fixture.current + 7))
        try tap(runtime, "day.9")
        XCTAssertEqual(runtime.value(of: "chosenDay"), .int(fixture.current + 9))
        XCTAssertEqual(runtime.value(of: "finished"), false)
        try tap(runtime, "previous")
        XCTAssertNotEqual(row(runtime, "day.9")?.style.accessibilityValue, "Selected")
        try tap(runtime, "next")
        XCTAssertEqual(row(runtime, "day.9")?.style.accessibilityValue, "Selected")
        XCTAssertTrue(fixture.calls.isEmpty)
    }
}
