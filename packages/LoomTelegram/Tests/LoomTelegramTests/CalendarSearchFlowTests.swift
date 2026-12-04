import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CalendarSearchFlowTests: XCTestCase {
    private static let legacyBehaviors = [
        "Open on the month of the supplied day, clamped to January 2013 and today, with that day selected and as many week rows as the month needs",
        "Step months with the chevrons and the Left and Right keys, stopping at January 2013 and the current month, in the direction of travel",
        "Jump to a month from the year and month menu under the month title",
        "A click selects an enabled day, a double click selects it and finishes; disabled days do nothing",
        "Done and Return finish with the selected day, the close button closes without a date",
        "Chat media previews come from the chat calendar media for the visible month",
    ]

    private final class Fixture {
        var calls: [(String, [Value])] = []
        var clickCount = 1
        var previews: ((Value) -> Void)?
    }

    private let earliest = 100
    private let previous = 200
    private let current = 228
    private let daySeconds = 86_400

    private func dayDate(month: Int, day: Int) -> Int {
        (month + day - 1) * daySeconds
    }

    private func monthRecord(_ index: Int) -> Value {
        let offset = index == previous ? 0 : index == current ? 5 : 2
        let numberOfDays = index == previous ? 28 : 31
        return [
            "start": .int(index), "year": .int(index == earliest ? 2013 : 2026), "monthNumber": .int(index == earliest ? 1 : 2),
            "monthName": "Month", "yearName": .string(String(index)), "title": .string("Month \(index)"),
            "weekday": .int((offset + 1) % 7 + 1), "symbols": ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
            "previousMonth": .int(index == current ? previous : earliest), "nextMonth": .int(index == earliest ? previous : current),
            "currentMonth": .int(current), "currentYear": 2026, "today": .int(dayDate(month: current, day: 10)),
            "lowYear": 2013, "noYear": 4,
            "days": .list((1...numberOfDays).map { ["date": .int(dayDate(month: index, day: $0)), "title": .string("Day \($0)")] }),
        ]
    }

    private func screen(_ fixture: Fixture) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("CalendarUI/Sources/CalendarUI/Loom/calendar.search.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("calendarSearch.month") { args in
            args[0].asInt.map(self.monthRecord) ?? .null
        }
        libraries.implement("calendarSearch.monthMenuData") { args in
            fixture.calls.append(("calendarSearch.monthMenuData", args))
            return [
                "firstYear": 2026, "lastMonth": .int(self.current), "selectedMonth": args[0],
                "starts": [.int(self.earliest), .int(self.previous), .int(self.current), .int(self.current + 1)],
                "names": ["January", "February"],
            ]
        }
        libraries.implement("calendarSearch.clickCount") { _ in
            .int(fixture.clickCount)
        }
        libraries.implementSource("calendarModal.previews") { args, _, update in
            fixture.calls.append(("calendarModal.previews", args))
            fixture.previews = update
            update(.record([:]))
            return { fixture.previews = nil }
        }
        for name in ["ui.menu", "ui.done", "ui.pass"] {
            libraries.implementAction(name) { args, _ in
                fixture.calls.append((name, args))
            }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["analytics"], .string("app.calendar"))
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: [
            "month": .int(previous),
            "selectedDay": .int(dayDate(month: previous, day: 7)),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.handle("appear")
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

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func enabled(_ runtime: LoomRuntime, _ id: String) throws -> Bool {
        try !XCTUnwrap(row(runtime, id), id).style.disabled
    }

    private func names(_ fixture: Fixture, _ name: String) -> [[Value]] {
        fixture.calls.filter { $0.0 == name }.map(\.1)
    }

    func testMonthStepsByChevronsAndKeysWithinBounds() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        XCTAssertTrue(elements(runtime.root).contains { $0.style.text == "MON" })
        XCTAssertNotNil(row(runtime, "week.3"))
        XCTAssertNil(row(runtime, "week.4"))
        try tap(runtime, "previous")
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromLeft"))
        XCTAssertFalse(try enabled(runtime, "previous"))
        XCTAssertNotNil(row(runtime, "week.4"))
        runtime.handle("key", ["left", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(previous))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string(""))
        try tap(runtime, "next")
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        XCTAssertFalse(try enabled(runtime, "next"))
        XCTAssertNotNil(row(runtime, "week.5"))
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        runtime.handle("key", ["up", ["cmd"]])
        XCTAssertEqual(names(fixture, "ui.pass").count, 1)
        XCTAssertEqual(names(fixture, "calendarModal.previews").last, [.int(current)])
    }

    func testMonthMenuJumpsToPickedMonth() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        try tap(runtime, "month")
        XCTAssertEqual(names(fixture, "calendarSearch.monthMenuData").last, [.int(previous)])
        XCTAssertEqual(names(fixture, "ui.menu").last, ["monthPicked", [
            ["title": "2026", "items": [
                ["title": "January", "id": .int(earliest), "checked": false],
                ["title": "February", "id": .int(previous), "checked": true],
                ["title": "3", "id": .int(current), "checked": false],
            ]],
        ]])
        runtime.handle("monthPicked", [.int(earliest)])
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromLeft"))
        runtime.handle("monthPicked", [.int(current)])
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromRight"))
    }

    func testClickSelectsDoubleClickAndReturnFinish() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        try tap(runtime, "day.12")
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(dayDate(month: previous, day: 12)))
        XCTAssertTrue(names(fixture, "ui.done").isEmpty)
        runtime.handle("key", ["return"])
        XCTAssertEqual(names(fixture, "ui.done").last, [.int(dayDate(month: previous, day: 12))])
        fixture.clickCount = 2
        try tap(runtime, "day.20")
        XCTAssertEqual(names(fixture, "ui.done").last, [.int(dayDate(month: previous, day: 20))])
        try tap(runtime, "done")
        XCTAssertEqual(names(fixture, "ui.done").count, 3)
        try tap(runtime, "close")
        XCTAssertEqual(names(fixture, "ui.done").last, [])
    }

    func testDisabledDaysDoNothing() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        try tap(runtime, "next")
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        XCTAssertFalse(try enabled(runtime, "day.20"))
        let element = try XCTUnwrap(row(runtime, "day.20"))
        if let action = element.style.onTap { runtime.perform(action: action, on: element) }
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(dayDate(month: previous, day: 7)))
        XCTAssertTrue(names(fixture, "ui.done").isEmpty)
    }

    func testPreviewsShowForTheVisibleMonth() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        fixture.previews?(.record([String(dayDate(month: previous, day: 7)): .string("calendarPreview:x")]))
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime.root).contains { $0.style.image == "calendarPreview:x" })
    }
}
