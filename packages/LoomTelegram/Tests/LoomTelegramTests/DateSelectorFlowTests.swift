import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DateSelectorFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String, args: [Value]

        init(_ name: String, _ args: [Value] = []) { (self.name, self.args) = (name, args) }
    }

    private final class Fixture: LoomEnvironment {
        var loomTimeZone: TimeZone { calendar?.timeZone ?? TimeZone(secondsFromGMT: 0)! }
        func localized(_ key: String) -> String { DateSelectorFlowTests.strings[key] ?? key }
        let today = 20 * 86400
        var now: Double = 0
        var online = false
        var premium = true
        var calls: [Call] = []
        var results: [Value] = []
        var calendar: Calendar?

        init() { now = Double(today + 10 * 3600 + 30 * 60 + 15) }

        func moment(_ seconds: Int) -> Value {
            if let calendar {
                let date = Date(timeIntervalSince1970: Double(seconds)), start = calendar.startOfDay(for: date)
                let clock = calendar.dateComponents([.day, .hour, .minute, .second], from: date)
                return [
                    "start": .int(Int(start.timeIntervalSince1970)), "title": .string("Day \(clock.day!)"),
                    "today": .bool(calendar.isDate(date, inSameDayAs: Date(timeIntervalSince1970: now))),
                    "hours": .int(clock.hour!), "minutes": .int(clock.minute!), "seconds": .int(clock.second!),
                    "time": .string(String(format: "%02d:%02d", clock.hour!, clock.minute!)),
                ]
            }
            let start = seconds - seconds % 86400
            let clock = seconds - start, hours = clock / 3600, minutes = clock % 3600 / 60
            return [
                "start": .int(start), "title": .string(start == today ? "Today" : "Day \(start / 86400)"), "today": .bool(start == Int(now) - Int(now) % 86400),
                "hours": .int(hours), "minutes": .int(minutes), "seconds": .int(clock % 60),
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
        "Chat.SuggestPost.Publish.DateConfirm": "Publish %@",
        "Time.PreciseMediumDate_m1": "Jan %@ at %@",
    ]

    private func screen(_ fixture: Fixture, mode: String = "schedule", start: Int?, period: Value = .null, info: String = "", action: String = "", doneTitleKey: String = "") throws -> LoomRustSession {
        let file = featureLoomFile("FeatureScreensUI/Sources/FeatureScreensUI/Loom/app.date_picker.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("app.dateMoment") { args in fixture.moment(args[0].asInt ?? Int(args[0].asDouble ?? 0)) }
        libraries.implement("app.now") { _ in .double(fixture.now) }
        libraries.implementSource("peers.peer") { _, _, update in
            update(mode == "schedule" ? ["isSelf": false, "presence": ["status": .string(fixture.online ? "present" : "recently")]] : .null)
            return {}
        }
        libraries.implementSource("account.isPremium") { _, _, update in
            update(.bool(fixture.premium))
            return {}
        }
        for name in ["ui.pickDay", "ui.shakeWhole", "ui.menu", "ui.alert", "ui.pass", "navigate.premium"] {
            libraries.implementAction(name) { args, _ in fixture.calls.append(Call(name, args)) }
        }
        libraries.implementAction("ui.done") { args, _ in fixture.results.append(args.first ?? .null) }
        LoomTelegramModules.register()
        let document = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(document.meta["presentation"], "modal")
        XCTAssertEqual(document.meta["analytics"], "app.date_picker")
        XCTAssertEqual(document.meta["closeButton"], true)
        XCTAssertEqual(document.meta["width"], 330)
        XCTAssertEqual(document.meta["ready"], "online")
        XCTAssertEqual(document.meta["returnKey"], "primary")
        XCTAssertEqual(document.meta["buttonState"], "button")
        let runtime = LoomRustSession(document: document, environment: fixture, initialState: [
            "mode": .string(mode), "peerId": .string(mode == "schedule" ? "2" : ""), "start": start.map { .int($0) } ?? .null, "period": period,
            "info": .string(info), "action": .string(action), "doneTitleKey": .string(doneTitleKey),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRustSession) -> Element? { find(runtime, id) }

    private func pickTime(_ value: Value, in runtime: LoomRustSession) throws {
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
        try tap(runtime, "online")
        XCTAssertEqual(fixture.results, [["online": true, "period": 604800]])
    }

    func testPickingADayKeepsTheTime() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400 + 7 * 3600 + 5 * 60)
        XCTAssertTrue(try XCTUnwrap(element("day", in: runtime)).style.tapOnPress)
        try tap(runtime, "day")
        XCTAssertEqual(fixture.calls, [Call("ui.pickDay", ["dayPicked", "day", .int(fixture.today + 86400)])])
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

        let action = try screen(fixture, mode: "dateAction", start: fixture.today + 12 * 3600, action: "Publish Now", doneTitleKey: "Chat.SuggestPost.Publish.DateConfirm")
        func buttonTitle(_ rt: LoomRustSession) -> String { if case let .record(r)? = rt.value(of: "button") { return r["title"]?.asString ?? "" }; return "" }
        let firstTitle = buttonTitle(action)
        try pickTime(time(13, 0, 30), in: action)
        let secondTitle = buttonTitle(action)
        XCTAssertTrue(firstTitle.hasPrefix("Publish ") && secondTitle.hasPrefix("Publish ") && firstTitle != secondTitle)
    }

    func testEditingTheSuggestedTimeFollowsTheClockUntilADayIsPicked() throws {
        let fixture = Fixture()
        fixture.now = Double(fixture.today + 23 * 3600 + 52 * 60)
        let runtime = try screen(fixture, start: nil), tomorrow = Value.int(fixture.today + 86400)
        func edit(_ value: Value) throws -> Value? { try pickTime(value, in: runtime); return runtime.value(of: "sendTitle") }
        XCTAssertEqual(try [time(23, 58), time(0, 30), time(23, 58)].map(edit), ["Send today at 23:58", "Send on Day 21 at 00:30", "Send today at 23:58"])
        XCTAssertTrue(runtime.handle("dayPicked", [tomorrow]))
        XCTAssertEqual(try edit(time(23, 57)), "Send on Day 21 at 23:57")
    }

    func testSendReturnsTheMoment() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 12 * 3600, period: 86400)
        try tap(runtime, "send")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 12 * 3600), "period": 86400], ["date": .int(fixture.today + 12 * 3600), "period": 86400]])
    }

    func testPastTimeShakesInsteadOfSending() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 12 * 3600)
        try pickTime(time(9, 0), in: runtime)
        try tap(runtime, "send")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.calls, [Call("ui.shakeWhole", ["time"]), Call("ui.shakeWhole", ["time"])])
        XCTAssertTrue(fixture.results.isEmpty)
        fixture.now = Double(fixture.today + 86400 + 60)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, [["date": .int(fixture.today + 9 * 3600), "period": .null]])
    }

    private func newYork(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> (Fixture, (Int, Int, Int, Int) -> Int, Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let unix = { (month: Int, day: Int, hour: Int, minute: Int) in
            Int(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!.timeIntervalSince1970)
        }
        let fixture = Fixture()
        fixture.calendar = calendar
        fixture.now = Double(unix(month, day, hour, minute))
        return (fixture, unix, unix(month, day, 0, 0))
    }

    func testEditingMinutesKeepsThePickedDayAfterChangingTimeZone() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0)), ny = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let (_, unix, _) = try newYork(1, 12)
        let inNewYork = unix(1, 15, 18, 0), inUTC = inNewYork - 5 * 3600
        for (from, start, to, expected) in [(utc, inUTC, ny, inNewYork), (ny, inNewYork, utc, inUTC)] {
            let (fixture, _, _) = try newYork(1, 12)
            fixture.calendar?.timeZone = from
            let runtime = try screen(fixture, start: start)
            XCTAssertEqual(runtime.value(of: "time"), time(18, 0))
            fixture.calendar?.timeZone = to
            runtime.refreshEnvironment()
            try pickTime(time(18, 1), in: runtime)
            XCTAssertEqual(runtime.value(of: "sendTitle"), "Send on Day 15 at 18:01")
            try tap(runtime, "send")
            XCTAssertEqual(fixture.results, [["date": .int(expected + 60), "period": .null]])
        }
    }

    func testClockChangeDaysKeepThePickedTime() throws {
        for (month, day) in [(3, 14), (11, 7)] {
            let (fixture, unix, midnight) = try newYork(month, day - 2, 12)
            let runtime = try screen(fixture, start: midnight + 86400 + 15 * 3600)
            XCTAssertTrue(runtime.handle("dayPicked", [.int(unix(month, day, 0, 0))]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "time"), time(15, 0))
            for (hour, minute) in [(0, 30), (9, 0), (15, 0), (23, 30)] {
                try pickTime(time(hour, minute), in: runtime)
                XCTAssertEqual(runtime.value(of: "time"), time(hour, minute))
                XCTAssertEqual(runtime.value(of: "sendTitle"), .string(String(format: "Send on Day %d at %02d:%02d", day, hour, minute)))
                try tap(runtime, "send")
                XCTAssertEqual(fixture.results.last, ["date": .int(unix(month, day, hour, minute)), "period": .null])
            }
        }
    }

    func testSkippedHourMovesForward() throws {
        let (fixture, unix, _) = try newYork(3, 12)
        let runtime = try screen(fixture, start: unix(3, 14, 12, 0))
        try pickTime(time(2, 30), in: runtime)
        XCTAssertEqual(runtime.value(of: "time"), time(3, 30))
        try tap(runtime, "send")
        XCTAssertEqual(fixture.results, [["date": .int(unix(3, 14, 3, 30)), "period": .null]])
    }

    func testPastTimeOnClockChangeDaysMovesToTheNextMinute() throws {
        for (month, day, hour, minute, next) in [(3, 14, 23, 59, (15, 0, 0)), (11, 7, 23, 20, (7, 23, 21))] {
            let (fixture, unix, midnight) = try newYork(month, day, hour, minute)
            let runtime = try screen(fixture, start: midnight + 3600)
            XCTAssertEqual(runtime.value(of: "time"), time(next.1, next.2))
            try tap(runtime, "send")
            XCTAssertEqual(fixture.results, [["date": .int(unix(month, next.0, next.1, next.2)), "period": .null]])
        }
    }

    func testRepeatMenuWithPremium() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, start: fixture.today + 86400)
        XCTAssertFalse(try XCTUnwrap(element("repeat", in: runtime)).style.tapOnPress)
        try tap(runtime, "repeat")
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
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "theme:Icon_EmojiLock:text" { lock = true } }
        XCTAssertFalse(lock)
    }

    func testRepeatWithoutPremiumShowsTheTip() throws {
        let fixture = Fixture()
        fixture.premium = false
        let runtime = try screen(fixture, start: fixture.today + 86400, period: 86400)
        var lock = false
        runtime.root.forEachDescendant { if $0.kind == .image, $0.style.image == "theme:Icon_EmojiLock:text" { lock = true } }
        XCTAssertTrue(lock)
        XCTAssertTrue(texts(runtime).contains("Every Day"))
        try tap(runtime, "repeat")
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
        let runtime = try screen(fixture, mode: "dateAction", start: fixture.today + 86400 + 3600 + 42, info: "Publish the post at the chosen time.", action: "Publish Now")
        XCTAssertEqual(element("info", in: runtime)?.style.text, "Publish the post at the chosen time.")
        XCTAssertEqual(texts(runtime), ["Day 21", "at", "Publish the post at the chosen time.", "Publish Now"])
        XCTAssertNil(element("repeat", in: runtime))
        XCTAssertNil(element("send", in: runtime))
        XCTAssertEqual(runtime.value(of: "time"), time(1, 0, 42))
        XCTAssertEqual(element("time.picker", in: runtime)?.style.markers, time(1, 0, 42))
        try tap(runtime, "action")
        XCTAssertEqual(fixture.results, ["action"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(fixture.results, ["action", ["date": .int(fixture.today + 86400 + 3600 + 42), "period": .null]])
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
        FixedMeasurer().layout(runtime, in: CGSize(width: 330, height: 400))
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

    func testOpeningAt2359AdvancesToTomorrowMidnightWithValidSendTitle() throws {
        let fixture = Fixture()
        fixture.now = Double(fixture.today + 23 * 3600 + 59 * 60 + 10)
        let runtime = try screen(fixture, start: fixture.today + 23 * 3600)
        XCTAssertEqual(runtime.value(of: "sendTitle"), .string("Send on Day 21 at 00:00"))
        XCTAssertEqual(runtime.value(of: "time"), time(0, 0))
        XCTAssertEqual(runtime.value(of: "day"), ["start": .int(fixture.today + 86400), "title": .string("Day 21")])
    }
}
