import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-249):
// - ChatUIHooksInstall makeCalendarModal: threads, secret chats and hidden-history chats open a date-only calendar (no previews, no selection); other chats open the chat calendar
// - CalendarController.swift:192,197-205: open on the supplied month with the supplied day selected; Monday-first weeks; 4-6 rows
// - CalendarMonthController.swift:427-434,485-506: back/next month buttons, disabled before January 2013 and after the current month
// - CalendarController.swift:127-139: Left/Right arrow keys step months (NOT reachable in the app: LoomScreenController routes only Delete and Cmd+F to on key)
// - CalendarMonthController.swift:436-483 + CalendarController.swift:211-238: descending year menu from the title; keep the day, clamp to month end and today
// - CalendarMonthController.swift:107-121: future days disabled; today marked
// - CalendarController.swift:167-179 + ChatCalendarController.swift:234-237: a normal pick returns the day and closes; close button closes without a date
// - ChatCalendarController.swift:70-104,238-240,255-257: sparse media calendar previews (photo/video, newest per day, no secret media), loadMore, refresh on change
// - ChatCalendarController.swift:241-246,116-131: selection allowed at once in user chats, after the peer lookup (chatCalendarCanClearRange) elsewhere
// - CalendarModalController.swift:127-132 + CalendarController.swift:41-46,60-75: Select/Cancel toggles selecting and resets the range; endpoint tap clears, single day extends either way, else restarts
// - CalendarModalController.swift:55-56,134-140: title shows the selected-day count; Clear button text this day/these days, enabled only with a range
// - ChatCalendarController.swift:199-211: range is start of first day to start of the day after the last day; peer looked up before confirming
// - ChatCalendarController.swift:216-227: users: confirm with "delete for me and X" option (not self, not bots), removeMessagesInRange forEveryone/forLocalPeer, close, notice for both sides / for me
// - ChatCalendarController.swift:159-182: channels: all-messages or own-messages text (own: fromId = me); legacy groups: admin/creator get the delete-for-all option
// - ChatCalendarController.swift:183-196: search ids under modal progress, empty -> NothingToDelete notice and stay open, else deleteMessagesInteractively (channel or option -> forEveryone), close, notice with count

final class CalendarModalFlowTests: XCTestCase {
    private static let legacyBehaviors = [
        "Open the supplied month with the supplied day selected, a Monday-first week, and four, five or six rows",
        "Move by month with arrows and arrow keys, stop at January 2013 and the current month, and animate in the direction of travel",
        "Open the descending year menu from the month title and select a year, keeping the day or clamping to month end or today",
        "Keep future days disabled, distinguish today, return a local day and close on a normal pick, or close without a date",
        "Publish chat media as it loads and replace the previews when changing month, with no previews in a date-only calendar",
        "Allow selection immediately in user chats, after a permission reply in eligible groups and channels, and never in date-only or ineligible chats",
        "Toggle Select and Cancel, clear selection on cancel or an endpoint tap, extend one day in either direction, and restart a completed range on another day",
        "Keep a range across months, count both endpoints, update the modal title and clear button, and disable Clear without a range",
        "Look up the peer and validate the exact selected range before confirming, with no deletion on lookup failure or confirmation dismissal",
        "Confirm user, group-admin and group-member deletion with their respective options, and channel deletion with all-messages or own-messages text",
        "Forward the confirmed scope, allow cancellation of the group lookup, keep an empty result open with a notice, and close with the correct success notice",
    ]

    private struct Call: Equatable {
        let name: String
        let arguments: [Value]
        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Fixture {
        var calls: [Call] = []
        var replies: [String: [Value]] = [:]
        var permission: ((Value) -> Void)?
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

    private func screen(_ fixture: Fixture, month: Int? = nil, selectable: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("CalendarUI/Sources/CalendarUI/Loom/calendar.modal.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("calendarModal.month") { args in
            args[0].asInt.map(self.monthRecord) ?? .null
        }
        libraries.implement("calendarModal.changeYear") { args in
            fixture.calls.append(Call("calendarModal.changeYear", args))
            let candidate: Value
            switch args[2].asInt {
            case 2013: candidate = ["month": .int(self.earliest), "day": .int(self.dayDate(month: self.earliest, day: 28))]
            case 2026: candidate = ["month": .int(self.current), "day": .int(self.dayDate(month: self.current, day: 10))]
            default: return .null
            }
            return ["candidate": candidate, "dayNumber": 1, "lastDayNumber": 31, "today": ["day": .int(self.dayDate(month: self.current, day: 10)), "month": .int(self.current)],
                    "year": args[2], "noYear": 4, "lowYear": 2013, "currentYear": 2026]
        }
        libraries.implement("calendarModal.dayCount") { args in
            guard let start = args[0].asInt, let end = args[1].asInt else { return .int(0) }
            return .int((end - start) / self.daySeconds + 1)
        }
        libraries.implementSource("calendarModal.canSelect") { _, _, update in
            fixture.permission = update
            return { fixture.permission = nil }
        }
        libraries.implementSource("calendarModal.previews") { args, _, update in
            fixture.calls.append(Call("calendarModal.previews", args))
            fixture.previews = update
            update(.record([:]))
            return { fixture.previews = nil }
        }
        for name in ["calendarModal.prepareClear", "calendarModal.clear", "ui.menu", "ui.confirm", "ui.confirmOption", "ui.done", "ui.toast", "ui.pass"] {
            libraries.implementAction(name) { args, call in
                fixture.calls.append(Call(name, args))
                if let event = args.first?.asString, let reply = fixture.replies.removeValue(forKey: event) {
                    call.send(event, reply)
                }
            }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["titleState"], .string("heading"))
        XCTAssertEqual(document.meta["rightButton"], .string("selectButton"))
        let month = month ?? previous
        let environment = try EnglishFlowEnvironment()
        let runtime = LoomRuntime(document: document, environment: environment, initialState: [
            "month": .int(month),
            "selectedDay": .int(dayDate(month: month, day: 7)),
            "canSelectInitially": .bool(selectable),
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

    private func field(_ runtime: LoomRuntime, _ key: String) -> Value? {
        guard case let .record(record)? = runtime.value(of: "selectButton") else { return nil }
        return record[key]
    }

    private func settle(_ runtime: LoomRuntime) {
        let delivered = expectation(description: "Loom delivers asynchronous replies")
        func advance(_ turns: Int) {
            if turns == 0 {
                delivered.fulfill()
            } else {
                DispatchQueue.main.async { advance(turns - 1) }
            }
        }
        advance(4)
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id), on: element)
        settle(runtime)
    }

    private func enabled(_ runtime: LoomRuntime, _ id: String) throws -> Bool {
        try !XCTUnwrap(row(runtime, id), id).style.disabled
    }

    func testMonthNavigationUsesCalendarBoundsAndVariableWeekCounts() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(dayDate(month: previous, day: 7)))
        XCTAssertTrue(elements(runtime.root).contains { $0.style.text == "MON" })
        XCTAssertNotNil(row(runtime, "week.3"))
        XCTAssertNil(row(runtime, "week.4"))
        try tap(runtime, "previous")
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromLeft"))
        XCTAssertFalse(try enabled(runtime, "previous"))
        XCTAssertNotNil(row(runtime, "week.4"))
        XCTAssertNil(row(runtime, "week.5"))
        runtime.handle("key", ["left", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(previous))
        try tap(runtime, "next")
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        XCTAssertEqual(runtime.value(of: "transitionDirection"), .string("pushFromRight"))
        XCTAssertNotNil(row(runtime, "week.5"))
        XCTAssertFalse(try enabled(runtime, "next"))
        XCTAssertTrue(try enabled(runtime, "day.10"))
        XCTAssertFalse(try enabled(runtime, "day.11"))
        runtime.handle("key", ["right", ["option"]])
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        runtime.handle("key", ["delete"])
        XCTAssertEqual(fixture.calls.last, Call("ui.pass"))
    }

    func testBothYearMenuGesturesAndClampedYearReplies() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        fixture.replies["yearPicked"] = [2013]
        try tap(runtime, "year")
        let years: Value = .list((2013...2026).reversed().map { ["title": .string(String($0)), "id": .int($0)] })
        XCTAssertTrue(fixture.calls.contains(Call("ui.menu", ["yearPicked", years])))
        XCTAssertTrue(fixture.calls.contains(Call("calendarModal.changeYear", [.int(previous), .int(dayDate(month: previous, day: 7)), 2013])))
        XCTAssertEqual(runtime.value(of: "month"), .int(earliest))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(dayDate(month: earliest, day: 28)))
        fixture.replies["yearPicked"] = [2026]
        try tap(runtime, "year", menu: true)
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
        XCTAssertEqual(runtime.value(of: "selectedDay"), .int(dayDate(month: current, day: 10)))
        runtime.handle("yearPicked", [2012])
        XCTAssertEqual(runtime.value(of: "month"), .int(current))
    }

    func testPlainPickFutureValidationAndHeaderClose() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, month: current)
        XCTAssertEqual(field(runtime, "hidden"), .bool(true))
        runtime.handle("rightButton")
        XCTAssertNil(row(runtime, "clear"))
        try tap(runtime, "day.11")
        XCTAssertFalse(fixture.calls.contains { $0.name == "ui.done" })
        try tap(runtime, "day.10")
        XCTAssertEqual(fixture.calls.last, Call("ui.done", [.int(dayDate(month: current, day: 10))]))
        runtime.handle("closeButton")
        XCTAssertEqual(fixture.calls.last, Call("ui.done"))
        XCTAssertFalse(runtime.handle("close"))
    }

    func testPermissionsAndMediaUpdateAfterOpening() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        XCTAssertEqual(field(runtime, "hidden"), .bool(true))
        XCTAssertEqual(runtime.value(of: "previews"), .record([:]))
        fixture.permission?(.bool(false))
        settle(runtime)
        XCTAssertEqual(field(runtime, "hidden"), .bool(true))
        fixture.permission?(.bool(true))
        fixture.previews?(.record([String(dayDate(month: previous, day: 8)): .string("fixture:video")]))
        settle(runtime)
        XCTAssertEqual(field(runtime, "hidden"), .bool(false))
        XCTAssertTrue(elements(try XCTUnwrap(row(runtime, "day.8"))).contains { $0.style.image == "fixture:video" })
        try tap(runtime, "next")
        XCTAssertTrue(fixture.calls.contains(Call("calendarModal.previews", [.int(current)])))
        XCTAssertEqual(runtime.value(of: "previews"), .record([:]))
    }

    func testRangeTogglingAcrossMonthsAndCancel() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, selectable: true)
        XCTAssertEqual(field(runtime, "hidden"), .bool(false))
        runtime.handle("rightButton")
        XCTAssertEqual(field(runtime, "label"), .string("Modal.Cancel"))
        XCTAssertFalse(try enabled(runtime, "clear"))
        try tap(runtime, "clear")
        XCTAssertFalse(fixture.calls.contains { $0.name == "calendarModal.prepareClear" })
        try tap(runtime, "day.26")
        XCTAssertEqual(runtime.value(of: "heading"), .string("1 day selected"))
        XCTAssertTrue(try enabled(runtime, "clear"))
        XCTAssertTrue(elements(try XCTUnwrap(row(runtime, "clear"))).contains { $0.style.text == "Clear History For This Day" })
        try tap(runtime, "next")
        try tap(runtime, "day.2")
        XCTAssertEqual(runtime.value(of: "start"), .int(dayDate(month: previous, day: 26)))
        XCTAssertEqual(runtime.value(of: "end"), .int(dayDate(month: current, day: 2)))
        XCTAssertEqual(runtime.value(of: "heading"), .string("5 days selected"))
        XCTAssertTrue(elements(try XCTUnwrap(row(runtime, "clear"))).contains { $0.style.text == "Clear History For These Days" })
        try tap(runtime, "day.3")
        let third = Value.int(dayDate(month: current, day: 3))
        XCTAssertEqual(runtime.value(of: "start"), third)
        XCTAssertEqual(runtime.value(of: "end"), third)
        try tap(runtime, "previous")
        try tap(runtime, "day.25")
        XCTAssertEqual(runtime.value(of: "start"), .int(dayDate(month: previous, day: 25)))
        XCTAssertEqual(runtime.value(of: "end"), third)
        try tap(runtime, "day.25")
        XCTAssertEqual(runtime.value(of: "start"), .null)
        XCTAssertEqual(runtime.value(of: "heading"), .string("MessageCalendar.Title"))
        XCTAssertFalse(try enabled(runtime, "clear"))
        try tap(runtime, "day.7")
        runtime.handle("rightButton")
        XCTAssertEqual(runtime.value(of: "start"), .null)
        XCTAssertEqual(runtime.value(of: "end"), .null)
        XCTAssertNil(row(runtime, "clear"))
        XCTAssertEqual(field(runtime, "label"), .string("MessageCalendar.Select"))
    }

    func testMissingPeerAndConfirmationDismissalKeepTheRangeWithoutDeleting() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, selectable: true)
        runtime.handle("rightButton")
        try tap(runtime, "day.1")
        fixture.replies["clearPrepared"] = [.null]
        try tap(runtime, "clear")
        let selected = Value.int(dayDate(month: previous, day: 1))
        XCTAssertEqual(fixture.calls.last, Call("calendarModal.prepareClear", ["clearPrepared", selected, selected]))
        XCTAssertTrue(try enabled(runtime, "clear"))
        fixture.replies["clearPrepared"] = [["scope": "default", "days": 1]]
        try tap(runtime, "clear")
        XCTAssertEqual(fixture.calls.last, Call("ui.confirm", ["clearConfirmed", "Clear History For This Day", "Are you sure you want to delete all messages for the selected day?", "Delete"]))
        XCTAssertFalse(fixture.calls.contains { $0.name == "calendarModal.clear" })
        XCTAssertEqual(runtime.value(of: "start"), selected)
        XCTAssertTrue(try enabled(runtime, "clear"))
    }

    func testBothUserAndGroupCheckboxesAreInitiallyOffAndForwardTheChoice() throws {
        let cases: [(name: String?, option: String, outcome: String, notice: String)] = [
            ("Alice %1$@", "Delete for Me and Alice %1$@", "both", "Messages for 2 days deleted for both sides."),
            ("", "Delete for Me and ", "both", "Messages for 2 days deleted for both sides."),
            (nil, "Delete for all members", "messages", "2 messages deleted."),
        ]
        for (name, option, outcome, notice) in cases {
            let fixture = Fixture()
            let runtime = try screen(fixture, selectable: true)
            runtime.handle("rightButton")
            try tap(runtime, "day.1")
            try tap(runtime, "day.2")
            var plan: [String: Value] = ["scope": "default", "days": 2]
            if let name {
                plan["peerName"] = .string(name)
            } else {
                plan["canDeleteForAllMembers"] = true
            }
            fixture.replies["clearPrepared"] = [.record(plan)]
            fixture.replies["clearConfirmed"] = [.bool(true)]
            fixture.replies["clearFinished"] = [.string(outcome), 2]
            try tap(runtime, "clear")
            XCTAssertTrue(fixture.calls.contains(Call("ui.confirmOption", [
                "clearConfirmed", "Are you sure you want to delete all messages for the selected 2 days?", "Delete", .string(option), "Clear History For These Days", false,
            ])))
            XCTAssertTrue(fixture.calls.contains(Call("calendarModal.clear", ["clearFinished", true])))
            XCTAssertEqual(Array(fixture.calls.suffix(2)), [Call("ui.done"), Call("ui.toast", [.string(notice)])])
        }
    }

    func testChannelScopesEmptyAndCancelledResultsAndLocalSuccess() throws {
        for (scope, text, outcome, notice) in [
            ("all", "Are you sure you want to delete all messages for the selected day for all members?", "empty", "There are no messages to delete for the selected days."),
            ("own", "Are you sure you want to delete all your messages for the selected day?", "cancelled", ""),
            ("default", "Are you sure you want to delete all messages for the selected day?", "local", "Messages for 1 day deleted."),
        ] {
            let fixture = Fixture()
            let runtime = try screen(fixture, selectable: true)
            runtime.handle("rightButton")
            try tap(runtime, "day.4")
            fixture.replies["clearPrepared"] = [["scope": .string(scope), "days": 1]]
            fixture.replies["clearConfirmed"] = []
            fixture.replies["clearFinished"] = [.string(outcome), 1]
            try tap(runtime, "clear")
            XCTAssertTrue(fixture.calls.contains(Call("ui.confirm", ["clearConfirmed", "Clear History For This Day", .string(text), "Delete"])))
            XCTAssertTrue(fixture.calls.contains(Call("calendarModal.clear", ["clearFinished", false])))
            XCTAssertEqual(fixture.calls.contains(Call("ui.done")), outcome == "local")
            if !notice.isEmpty { XCTAssertEqual(fixture.calls.last, Call("ui.toast", [.string(notice)])) }
            XCTAssertEqual(runtime.value(of: "busy"), .string(""))
            XCTAssertTrue(try enabled(runtime, "clear"))
        }
    }

    func testDeletionInProgressLocksTheCalendarUntilTheServerReplies() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, selectable: true)
        runtime.handle("rightButton")
        try tap(runtime, "day.1")
        fixture.replies["clearPrepared"] = [["scope": "default", "days": 1]]
        fixture.replies["clearConfirmed"] = []
        try tap(runtime, "clear")
        let selected = Value.int(dayDate(month: previous, day: 1))
        XCTAssertTrue(fixture.calls.contains(Call("calendarModal.clear", ["clearFinished", false])))
        XCTAssertEqual(runtime.value(of: "busy"), .string("clearing"))
        XCTAssertFalse(try enabled(runtime, "clear"))
        XCTAssertFalse(try enabled(runtime, "day.2"))
        try tap(runtime, "day.2")
        XCTAssertEqual(runtime.value(of: "start"), selected)
        XCTAssertEqual(runtime.value(of: "end"), selected)
        runtime.handle("rightButton")
        XCTAssertEqual(field(runtime, "label"), .string("Modal.Cancel"))
        XCTAssertFalse(fixture.calls.contains { $0.name == "ui.done" })
        runtime.handle("clearFinished", ["messages", 3])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "busy"), .string(""))
        XCTAssertEqual(Array(fixture.calls.suffix(2)), [Call("ui.done"), Call("ui.toast", ["3 messages deleted."])])
    }

    private final class StubMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, 120), height: 18)
        }

        func imageSize(_ element: Element) -> CGSize {
            CGSize(width: 12, height: 12)
        }
    }

    private func absoluteMinY(_ element: Element) -> CGFloat {
        var y = element.frame.minY
        var parent = element.parent
        while let current = parent {
            y += current.frame.minY
            parent = current.parent
        }
        return y
    }

    func testModalScrollLayoutMeasuresHeightAndClearsHeader() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, month: previous, selectable: true)
        let scroll = try XCTUnwrap(elements(runtime.root).first { $0.kind == .scroll })
        scroll.contentInsetTop = 46
        let engine = LayoutEngine(measurer: StubMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 300))

        XCTAssertEqual(scroll.contentSize.height - scroll.contentInsetTop, 260)
        XCTAssertGreaterThanOrEqual(absoluteMinY(try XCTUnwrap(row(runtime, "year"))), 56)
        XCTAssertGreaterThanOrEqual(absoluteMinY(try XCTUnwrap(row(runtime, "previous"))), 56)
        XCTAssertGreaterThanOrEqual(absoluteMinY(try XCTUnwrap(row(runtime, "next"))), 56)
        XCTAssertEqual(absoluteMinY(try XCTUnwrap(row(runtime, "week.0"))), 128)

        try tap(runtime, "next")
        engine.layout(runtime.root, in: CGSize(width: 380, height: 300))
        XCTAssertEqual(scroll.contentSize.height - scroll.contentInsetTop, 344)

        runtime.handle("rightButton")
        _ = runtime.flush()
        engine.layout(runtime.root, in: CGSize(width: 380, height: 300))
        XCTAssertEqual(scroll.contentSize.height - scroll.contentInsetTop, 408)
        let clear = try XCTUnwrap(row(runtime, "clear"))
        XCTAssertEqual(clear.frame.minX, 20)
        XCTAssertEqual(clear.frame.width, 340)
        XCTAssertEqual(clear.frame.height, 40)
    }
}
