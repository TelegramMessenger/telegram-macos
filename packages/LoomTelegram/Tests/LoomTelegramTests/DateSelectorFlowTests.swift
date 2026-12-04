// Legacy behaviour (DateSelectorModalController), each asserted below:
// 1. It opens at the default date: the day picker shows that day and the time picker its local time, with seconds only outside scheduling (testScheduleOpensAtTheDefaultDate, testDateModeKeepsSeconds).
// 2. A default moment already past today moves the time to the next whole minute after now (testPastTimeTodayMovesToTheNextMinute).
// 3. Scheduling waits for the one-shot presence read (meta ready) and shows "at", 120 pt pickers, the Repeat row and the Send button titled "Send today at"/"Send on ... at" (testScheduleOpensAtTheDefaultDate, testOtherDaysTitleTheSendButtonWithTheDay).
// 4. Send When Online shows only while the scheduled chat's user is online and returns the online moment with the period (testSendWhenOnline).
// 5. A click on the day opens the future-only calendar under it; a picked day keeps the time, and today with a time already past moves to the next minute (testPickingADayKeepsTheTime, testPickingTodayClampsAPastTime).
// 6. Editing the time retitles Send and, for dateAction, the modal button through the caller's done title (testEditingTheTimeRetitles).
// 7. Send, Return and the modal button return the moment and the period; today with a past time shakes the time picker and returns nothing (testSendReturnsTheMoment, testPastTimeShakesInsteadOfSending).
// 8. Repeat with Premium opens the menu of the eight periods and the pick is returned; without Premium it shows the lock and the Premium tip, and the tip opens Premium (testRepeatMenuWithPremium, testRepeatWithoutPremiumShowsTheTip).
// 9. A period the list doesn't know is titled Never but kept and returned (testUnknownPeriodKeepsItsValue).
// 10. The X and Escape report a cancel; other keys pass; a plain close (outside click) reports nothing, so the caller hears a dismissal (testCloseAndEscapeCancel).
// 11. dateAction shows the info text and the action link, which reports the action; the button title comes from the caller (testDateActionShowsInfoAndAction).
// 12. The date mode has 135 pt pickers, no "at", no Repeat and no Send; the modal button selects (testDateModeKeepsSeconds).
// Not ported: the time list popover on the time picker (its handler casts the TimePicker to DatePicker<Date>, so it never opened in legacy).
// Host side, in DateSelectorLoomLibrary (Swift, not reachable from this test; checked by review and the packaged scene):
// - results to callbacks: "cancel" runs cancelled, a moment or "online" (scheduleWhenOnlineTimestamp) runs selectedAt with the period, "action" runs the caller's action and the close that follows reports dismissed, any other close reports dismissed once;
// - scheduling reports chat.schedule_message (meta analytics override), the other modes app.date_picker;
// - pickDay does nothing while a popover is shown (legacy hasPopover) and gives the calendar the modal's analytics context;
// - the time picker's keyboard focus: TimePicker is a field input, so the modal focuses its hours on open and keeps it the window responder, and LoomScreenController passes Tab/Left/Right to it (TimePickerTests, ScreenKeyRoutingTests).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DateSelectorFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Fixture {
        let today = 20 * 86400
        var now: Double = 0
        var online = false
        var premium = true
        var calls: [Call] = []
        var results: [Value] = []

        init() { now = Double(today + 10 * 3600 + 30 * 60 + 15) }

        func moment(_ seconds: Int) -> Value {
            let start = seconds - seconds % 86400
            let clock = seconds - start
            let hours = clock / 3600
            let minutes = clock % 3600 / 60
            return [
                "start": .int(start),
                "title": .string(start == today ? "Today" : "Day \(start / 86400)"),
                "today": .bool(start == Int(now) - Int(now) % 86400),
                "hours": .int(hours),
                "minutes": .int(minutes),
                "seconds": .int(clock % 60),
                "time": .string(String(format: "%02d:%02d", hours, minutes)),
            ]
        }
    }

    private static let strings = [
        "Schedule.SendToday": "Send today at %@",
        "Schedule.SendDate": "Send on %@ at %@",
        "Schedule.SendWhenOnline": "Send When Online",
        "ScheduleController.at": "at",
        "DateSelector.Schedule.Repeat": "Repeat",
        "DateSelector.Schedule.Repeat.Never": "Never",
        "DateSelector.Schedule.Repeat.EveryDay": "Every Day",
        "DateSelector.Schedule.Repeat.EveryWeek": "Every Week",
        "DateSelector.Schedule.Repeat.EveryTwoWeeks": "Every Two Weeks",
        "DateSelector.Schedule.Repeat.EveryMonth": "Every Month",
        "DateSelector.Schedule.Repeat.EveryThreeMonths": "Every Three Months",
        "DateSelector.Schedule.Repeat.EverySixMonths": "Every Six Months",
        "DateSelector.Schedule.Repeat.EveryYear": "Every Year",
        "DateSelector.Schedule.Repeat.PremiumInfo": "Subscribe to Telegram Premium to schedule repeating messages. [Read More]()",
        "Timer.Never": "Never (timer)",
    ]

    private func screen(_ fixture: Fixture, mode: String = "schedule", start: Int, period: Value = .null, info: String = "", action: String = "") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("DateSelectorUI/Sources/DateSelectorUI/Loom/app.date_picker.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("dateSelector.moment") { args in fixture.moment(args[0].asInt ?? Int(args[0].asDouble ?? 0)) }
        libraries.implement("dateSelector.now") { _ in .double(fixture.now) }
        libraries.implement("dateSelector.doneTitle") { args in .string("Publish \(args[0].asInt ?? -1)") }
        libraries.implementSource("dateSelector.sendWhenOnline") { _, _, update in
            update(.bool(fixture.online))
            return {}
        }
        libraries.implementSource("account.isPremium") { _, _, update in
            update(.bool(fixture.premium))
            return {}
        }
        for name in ["dateSelector.pickDay", "ui.shakeWhole", "ui.menu", "ui.alert", "ui.pass", "navigate.premium"] {
            libraries.implementAction(name) { args, _ in fixture.calls.append(Call(name, args)) }
        }
        libraries.implementAction("ui.done") { args, _ in fixture.results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], "modal")
        XCTAssertEqual(document.meta["analytics"], "app.date_picker")
        XCTAssertEqual(document.meta["closeButton"], true)
        XCTAssertEqual(document.meta["width"], 330)
        XCTAssertEqual(document.meta["ready"], "online")
        XCTAssertEqual(document.meta["returnKey"], "primary")
        XCTAssertEqual(document.meta["buttonState"], "button")
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: Self.strings), initialState: [
            "mode": .string(mode), "start": .int(start), "period": period, "hasSeconds": .bool(mode != "schedule"),
            "info": .string(info), "action": .string(action),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { element in
            if match == nil, element.style.id == id { match = element }
        }
        return match
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var found: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .text, !element.style.text.isEmpty { found.append(element.style.text) }
        }
        return found
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let target = try XCTUnwrap(element(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    private func pickTime(_ value: Value, in runtime: LoomRuntime) throws {
        let picker = try XCTUnwrap(element("time.picker", in: runtime))
        runtime.perform(action: try XCTUnwrap(picker.style.onChange), on: picker, arguments: [value])
        _ = runtime.flush()
    }

    private func time(_ hours: Int, _ minutes: Int, _ seconds: Value = .null) -> Value {
        ["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds]
    }

    func testScheduleOpensAtTheDefaultDate() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 15 * 3600 + 20 * 60 + 40)
        XCTAssertEqual(runtime.value(of: "time"), time(15, 20))
        XCTAssertEqual(element("time.picker", in: runtime)?.kind, .timePicker)
        XCTAssertEqual(element("time.picker", in: runtime)?.style.markers, time(15, 20))
        XCTAssertEqual(element("time.picker", in: runtime)?.style.width, 120)
        XCTAssertEqual(element("day", in: runtime)?.style.width, 120)
        XCTAssertEqual(texts(runtime), ["Today", "at", "Repeat", "Never", "Send today at 15:20"])
        XCTAssertNotNil(element("send", in: runtime))
        XCTAssertNil(element("online", in: runtime))
        XCTAssertNil(element("info", in: runtime))
        XCTAssertNil(element("action", in: runtime))
        XCTAssertEqual(runtime.value(of: "button"), [:])
        XCTAssertTrue(fixture.calls.isEmpty)
    }

    func testOtherDaysTitleTheSendButtonWithTheDay() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 3 * 86400 + 9 * 3600)
        XCTAssertEqual(texts(runtime), ["Day 23", "at", "Repeat", "Never", "Send on Day 23 at 09:00"])
    }

    func testPastTimeTodayMovesToTheNextMinute() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 8 * 3600)
        XCTAssertEqual(runtime.value(of: "time"), time(10, 31))
        XCTAssertTrue(texts(runtime).contains("Send today at 10:31"))
    }

    func testSendWhenOnline() throws {
        let fixture = Fixture()
        fixture.online = true
        let runtime = try screen(fixture, start: fixture.today + 86400, period: 604800)
        XCTAssertEqual(texts(runtime), ["Day 21", "at", "Repeat", "Every Week", "Send on Day 21 at 00:00", "Send When Online"])
        try tap("online", in: runtime)
        XCTAssertEqual(fixture.results, [["online": true, "period": 604800]])
    }

    func testPickingADayKeepsTheTime() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400 + 7 * 3600 + 5 * 60)
        XCTAssertTrue(try XCTUnwrap(element("day", in: runtime)).style.tapOnPress)
        try tap("day", in: runtime)
        XCTAssertEqual(fixture.calls, [Call("dateSelector.pickDay", ["dayPicked", "day", .int(fixture.today + 86400)])])
        XCTAssertTrue(runtime.handle("dayPicked", [.int(fixture.today + 5 * 86400)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "day"), ["start": .int(fixture.today + 5 * 86400), "title": "Day 25"])
        XCTAssertEqual(runtime.value(of: "time"), time(7, 5))
        XCTAssertTrue(texts(runtime).contains("Send on Day 25 at 07:05"))
    }

    func testPickingTodayClampsAPastTime() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400 + 7 * 3600)
        XCTAssertTrue(runtime.handle("dayPicked", [.int(fixture.today)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "time"), time(10, 31))
        XCTAssertTrue(texts(runtime).contains("Send today at 10:31"))
    }

    func testEditingTheTimeRetitles() throws {
        let fixture = Fixture()
        let schedule = try screen(fixture, start: fixture.today + 12 * 3600)
        try pickTime(time(18, 45), in: schedule)
        XCTAssertEqual(schedule.value(of: "time"), time(18, 45))
        XCTAssertTrue(texts(schedule).contains("Send today at 18:45"))

        let action = try screen(fixture, mode: "dateAction", start: fixture.today + 12 * 3600, action: "Publish Now")
        XCTAssertEqual(action.value(of: "button"), ["title": .string("Publish \(fixture.today + 12 * 3600)")])
        try pickTime(time(13, 0, 30), in: action)
        XCTAssertEqual(action.value(of: "button"), ["title": .string("Publish \(fixture.today + 13 * 3600 + 30)")])
    }

    func testSendReturnsTheMoment() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 12 * 3600, period: 86400)
        try tap("send", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 12 * 3600), "period": 86400], ["date": .int(fixture.today + 12 * 3600), "period": 86400]])
    }

    func testPastTimeShakesInsteadOfSending() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 12 * 3600)
        try pickTime(time(9, 0), in: runtime)
        try tap("send", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.calls, [Call("ui.shakeWhole", ["time"]), Call("ui.shakeWhole", ["time"])])
        XCTAssertTrue(fixture.results.isEmpty)
        fixture.now = Double(fixture.today + 86400 + 60)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 9 * 3600), "period": .null]])
    }

    func testRepeatMenuWithPremium() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400)
        XCTAssertFalse(try XCTUnwrap(element("repeat", in: runtime)).style.tapOnPress)
        try tap("repeat", in: runtime)
        let menu = try XCTUnwrap(fixture.calls.first)
        XCTAssertEqual(menu.name, "ui.menu")
        XCTAssertEqual(menu.args.first, "periodPicked")
        let items = (menu.args[1].asList ?? []).map { item -> (String, Int) in
            guard case let .record(fields) = item else { return ("", -1) }
            return (fields["title"]?.text ?? "", fields["id"]?.asInt ?? -1)
        }
        let titles = items.map(\.0)
        XCTAssertEqual(titles, ["Never", "Every Day", "Every Week", "Every Two Weeks", "Every Month", "Every Three Months", "Every Six Months", "Every Year"])
        XCTAssertEqual(items.map(\.1), Array(0...7))
        XCTAssertTrue(runtime.handle("periodPicked", [.int(4)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "period"), 2592000)
        XCTAssertTrue(texts(runtime).contains("Every Month"))
        XCTAssertFalse(texts(runtime).contains(where: { $0.isEmpty }))
        XCTAssertTrue(runtime.handle("periodPicked", [.int(0)]))
        XCTAssertEqual(runtime.value(of: "period"), .null)
        XCTAssertTrue(runtime.handle("periodPicked", [.int(7)]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 86400), "period": 31536000]])
        var lock = false
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "icon.emojiLock" { lock = true } }
        XCTAssertFalse(lock)
    }

    func testRepeatWithoutPremiumShowsTheTip() throws {
        let fixture = Fixture()
        fixture.premium = false
        let runtime = try screen(fixture, start: fixture.today + 86400, period: 86400)
        var lock = false
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "icon.emojiLock" { lock = true } }
        XCTAssertTrue(lock)
        XCTAssertTrue(texts(runtime).contains("Every Day"))
        try tap("repeat", in: runtime)
        XCTAssertEqual(fixture.calls, [Call("ui.alert", ["Subscribe to Telegram Premium to schedule repeating messages. [Read More]()", "", "premiumInfo"])])
        XCTAssertTrue(runtime.handle("premiumInfo"))
        XCTAssertEqual(fixture.calls.last, Call("navigate.premium"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 86400), "period": 86400]])
    }

    func testUnknownPeriodKeepsItsValue() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400, period: 3600)
        XCTAssertTrue(texts(runtime).contains("Never (timer)"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 86400), "period": 3600]])
    }

    func testCloseAndEscapeCancel() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400)
        XCTAssertTrue(runtime.handle("closeButton"))
        XCTAssertTrue(runtime.handle("key", ["escape"]))
        XCTAssertEqual(fixture.results, ["cancel", "cancel"])
        for name in ["return", "tab", "up", "down", "left", "right", "delete", "search", "cmd1"] {
            XCTAssertTrue(runtime.handle("key", [.string(name)]))
        }
        XCTAssertEqual(fixture.calls, Array(repeating: Call("ui.pass"), count: 9))
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertEqual(fixture.results, ["cancel", "cancel"])
    }

    func testDateActionShowsInfoAndAction() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, mode: "dateAction", start: fixture.today + 86400 + 3600, info: "Publish the post at the chosen time.", action: "Publish Now")
        XCTAssertEqual(element("info", in: runtime)?.style.text, "Publish the post at the chosen time.")
        XCTAssertEqual(texts(runtime), ["Day 21", "at", "Publish the post at the chosen time.", "Publish Now"])
        XCTAssertNil(element("repeat", in: runtime))
        XCTAssertNil(element("send", in: runtime))
        XCTAssertEqual(runtime.value(of: "time"), time(1, 0, 0))
        XCTAssertEqual(element("time.picker", in: runtime)?.style.markers, time(1, 0, 0))
        try tap("action", in: runtime)
        XCTAssertEqual(fixture.results, ["action"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, ["action", ["date": .int(fixture.today + 86400 + 3600), "period": .null]])
    }

    func testDateModeKeepsSeconds() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, mode: "date", start: fixture.today + 2 * 86400 + 6 * 3600 + 7 * 60 + 8)
        XCTAssertEqual(runtime.value(of: "time"), time(6, 7, 8))
        XCTAssertEqual(element("time.picker", in: runtime)?.style.markers, time(6, 7, 8))
        XCTAssertEqual(element("time.picker", in: runtime)?.style.width, 135)
        XCTAssertEqual(element("day", in: runtime)?.style.width, 135)
        XCTAssertEqual(texts(runtime), ["Day 22"])
        for id in ["repeat", "send", "online", "info", "action"] {
            XCTAssertNil(element(id, in: runtime), id)
        }
        XCTAssertEqual(runtime.value(of: "button"), [:])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 2 * 86400 + 6 * 3600 + 7 * 60 + 8), "period": .null]])
    }

    func testLayoutKeepsTheRowsAsWideAsThePickers() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 330, height: 400))
        let day = try XCTUnwrap(element("day", in: runtime))
        let time = try XCTUnwrap(element("time", in: runtime))
        let repeatRow = try XCTUnwrap(element("repeat", in: runtime))
        let send = try XCTUnwrap(element("send", in: runtime))
        let pickers = try XCTUnwrap(element("pickers", in: runtime))
        XCTAssertEqual(pickers.frame, CGRect(x: 0, y: 0, width: 284, height: 30))
        XCTAssertEqual(day.frame, CGRect(x: 0, y: 0, width: 120, height: 30))
        XCTAssertEqual(time.frame, CGRect(x: 164, y: 0, width: 120, height: 30))
        XCTAssertEqual(repeatRow.parent?.frame, CGRect(x: 0, y: 50, width: 284, height: 50))
        XCTAssertEqual(repeatRow.frame.maxX, 284)
        XCTAssertEqual(send.frame, CGRect(x: 0, y: 110, width: 284, height: 40))
        XCTAssertEqual(pickers.parent?.parent?.frame.minX, 23)
    }
}
