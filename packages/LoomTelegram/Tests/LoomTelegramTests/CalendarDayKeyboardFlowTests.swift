import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CalendarDayKeyboardFlowTests: XCTestCase {
    private final class Fixture: LoomRuntimeDelegate {
        var keyboardFocus: Value = .null
        var focusReads = 0
        var controlActivations = 0

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            if name == "readKeyboardFocus" {
                focusReads += 1
                runtime.set("keyboardFocus", keyboardFocus)
            } else if name == "activateKeyboardFocus" {
                controlActivations += 1
            }
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

        var calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            return calendar
        }()
        var calls: [(String, [Value])] = []
        var future = false
        var limit: Date?

        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }

        func value(_ date: Date) -> Value { .int(Int(date.timeIntervalSince1970)) }

        func month(_ value: Value) -> Value {
            guard let timestamp = value.asInt else { return .null }
            let start = calendar.dateInterval(of: .month, for: Date(timeIntervalSince1970: Double(timestamp)))!.start
            let today = date(2024, 3, 12)
            let count = calendar.range(of: .day, in: .month, for: start)!.count
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "en_US")
            formatter.dateStyle = .full
            return [
                "start": self.value(start), "year": .int(calendar.component(.year, from: start)),
                "monthNumber": .int(calendar.component(.month, from: start)), "monthName": "Month", "yearName": "Year", "title": "Month Year",
                "weekday": .int(calendar.component(.weekday, from: start)), "symbols": ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
                "previousMonth": self.value(calendar.date(byAdding: .month, value: -1, to: start)!),
                "nextMonth": self.value(calendar.date(byAdding: .month, value: 1, to: start)!),
                "currentMonth": self.value(date(2024, 3, 1)), "currentYear": 2024, "today": self.value(today),
                "lowYear": 2013, "noYear": 4, "onlyFuture": .bool(future),
                "nextYearMonth": self.value(date(2025, 3, 1)), "nextYearDay": self.value(date(2025, 3, 12)),
                "limit": limit.map(self.value) ?? .null,
                "days": .list((0 ..< count).map { offset in
                    let date = calendar.date(byAdding: .day, value: offset, to: start)!
                    return ["date": self.value(date), "title": .string(formatter.string(from: date))]
                }),
            ]
        }
    }

    private let variants = ["picker", "modal", "search"]

    private func screen(_ variant: String, _ fixture: Fixture, current: Date) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("CalendarUI/Sources/CalendarUI/Loom/calendar.\(variant).loom")
        let libraries = LoomTelegramLibraries.registry()
        for name in ["calendarPicker.month", "calendarModal.month", "calendarSearch.month"] {
            libraries.implement(name) { fixture.month($0[0]) }
        }
        libraries.implementSource("calendarModal.previews") { _, _, update in update([:]); return {} }
        libraries.implementSource("calendarModal.canSelect") { _, _, update in update(false); return {} }
        libraries.implement("calendarSearch.clickCount") { _ in 1 }
        for name in ["ui.done", "ui.pass"] {
            libraries.implementAction(name) { args, _ in fixture.calls.append((name, args)) }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let compiled = try LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries)
        let document = try Document(data: XCTUnwrap(compiled.binary))
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: [
            "month": fixture.value(fixture.calendar.dateInterval(of: .month, for: current)!.start),
            "selectedDay": fixture.value(current),
        ], libraries: libraries, trust: .app)
        runtime.delegate = fixture
        runtime.activateSources()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func day(_ runtime: LoomRuntime, _ number: Int) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == "day.\(number)" { found = $0 } }
        return found
    }

    func testDayWeekAndMonthMovementPreservesPickerSelectionUntilReturn() throws {
        for variant in variants {
            let fixture = Fixture()
            let initial = fixture.date(2024, 3, 1)
            let runtime = try screen(variant, fixture, current: initial)
            runtime.handle("key", ["left", []])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 2, 29)), variant)
            runtime.handle("key", ["up", []])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 2, 22)), variant)
            runtime.handle("key", ["down", []])
            runtime.handle("key", ["right", ["option"]])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 12)), variant)
            XCTAssertEqual(runtime.value(of: "selectedDay"), fixture.value(variant == "search" ? fixture.date(2024, 3, 12) : initial), variant)
            XCTAssertTrue(fixture.calls.isEmpty, variant)
            runtime.handle("key", ["return", []])
            XCTAssertEqual(fixture.calls.last?.0, "ui.done", variant)
            XCTAssertEqual(fixture.calls.last?.1, [fixture.value(fixture.date(2024, 3, 12))], variant)
        }
    }

    func testCivilDayStepsCrossDaylightSavingWithoutAddingSeconds() throws {
        for variant in variants {
            let fixture = Fixture()
            let runtime = try screen(variant, fixture, current: fixture.date(2024, 3, 9))
            runtime.handle("key", ["right", []])
            runtime.handle("key", ["right", []])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 11)), variant)
            XCTAssertEqual(fixture.date(2024, 3, 11).timeIntervalSince(fixture.date(2024, 3, 10)), 23 * 3600)
        }
    }

    func testBoundsAndModifiedKeysDoNotActivateDates() throws {
        for variant in variants {
            let fixture = Fixture()
            let runtime = try screen(variant, fixture, current: fixture.date(2013, 1, 1))
            runtime.handle("key", ["left", []])
            runtime.handle("key", ["up", []])
            runtime.handle("key", ["left", ["option"]])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2013, 1, 1)), variant)
            let modifierSets: [Value] = [["cmd"], ["ctrl"], ["shift"], ["cmd", "option"]]
            for modifiers in modifierSets {
                runtime.handle("key", ["right", modifiers])
                runtime.handle("key", ["return", modifiers])
            }
            XCTAssertEqual(fixture.calls.filter { $0.0 == "ui.pass" }.count, 8, variant)
            XCTAssertFalse(fixture.calls.contains { $0.0 == "ui.done" }, variant)
        }
    }

    func testMonthBrowsingKeepsChosenDateAndReturnUsesFocusedDay() throws {
        for variant in variants {
            let fixture = Fixture()
            let initial = fixture.date(2024, 3, 12)
            let runtime = try screen(variant, fixture, current: initial)
            runtime.handle("step", [false])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 2, 12)), variant)
            XCTAssertEqual(runtime.value(of: "selectedDay"), fixture.value(initial), variant)
            runtime.handle("key", ["return", []])
            XCTAssertEqual(fixture.calls.last?.1, [fixture.value(fixture.date(2024, 2, 12))], variant)
        }
    }

    func testTabFocusedDayOverridesStaleCalendarFocusForReturnAndArrows() throws {
        for variant in variants {
            let fixture = Fixture()
            let runtime = try screen(variant, fixture, current: fixture.date(2024, 3, 1))
            fixture.keyboardFocus = ["number": 9]
            runtime.handle("key", ["right", []])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 10)), variant)
            fixture.keyboardFocus = ["number": 5]
            runtime.handle("key", ["return", []])
            XCTAssertEqual(fixture.calls.last?.1, [fixture.value(fixture.date(2024, 3, 5))], variant)
            XCTAssertEqual(fixture.focusReads, 2, variant)
        }
    }

    func testTabFocusedHeaderControlDoesNotActivateStoredDay() throws {
        for variant in variants {
            let fixture = Fixture()
            let initial = fixture.date(2024, 3, 1)
            let runtime = try screen(variant, fixture, current: initial)
            fixture.keyboardFocus = ["control": true, "id": "previous"]
            runtime.handle("key", ["return", []])
            XCTAssertEqual(fixture.controlActivations, 1, variant)
            XCTAssertFalse(fixture.calls.contains { $0.0 == "ui.done" }, variant)
            runtime.handle("key", ["right", []])
            XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(initial), variant)
            XCTAssertEqual(fixture.calls.last?.0, "ui.pass", variant)
        }
    }

    func testReturnDoesNotActivateFocusedClearHistoryOrUnknownControl() throws {
        let fixture = Fixture()
        let runtime = try screen("modal", fixture, current: fixture.date(2024, 3, 1))
        runtime.set("canSelectInitially", true)
        runtime.handle("rightButton")
        runtime.handle("pickDay", [fixture.value(fixture.date(2024, 3, 2))])
        XCTAssertEqual(runtime.value(of: "start"), fixture.value(fixture.date(2024, 3, 2)))
        for id in ["clear", "unknown"] {
            fixture.keyboardFocus = ["control": true, "id": .string(id)]
            runtime.handle("key", ["return", []])
            XCTAssertEqual(fixture.controlActivations, 0)
            XCTAssertEqual(runtime.value(of: "busy"), "")
            XCTAssertEqual(runtime.value(of: "start"), fixture.value(fixture.date(2024, 3, 2)))
            XCTAssertFalse(fixture.calls.contains { $0.0 == "ui.done" })
        }
    }

    func testAccessibleDatesAndFutureLimitStayEnabledOnlyWithinBounds() throws {
        let fixture = Fixture()
        fixture.future = true
        fixture.limit = fixture.date(2024, 3, 15)
        let runtime = try screen("picker", fixture, current: fixture.date(2024, 3, 12))
        XCTAssertEqual(day(runtime, 12)?.style.accessibilityLabel, "Tuesday, March 12, 2024")
        XCTAssertEqual(day(runtime, 12)?.style.accessibilitySelected, true)
        XCTAssertEqual(day(runtime, 11)?.style.disabled, true)
        XCTAssertEqual(day(runtime, 16)?.style.disabled, true)
        runtime.handle("key", ["up", []])
        XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 12)))
        runtime.handle("key", ["down", []])
        XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 15)))
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "focusedDay"), fixture.value(fixture.date(2024, 3, 15)))
        XCTAssertTrue(fixture.calls.isEmpty)
    }
}
