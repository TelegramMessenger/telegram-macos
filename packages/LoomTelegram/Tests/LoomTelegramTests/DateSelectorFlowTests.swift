import XCTest
import LoomCore
import LoomTelegram

final class DateSelectorFlowTests: XCTestCase {
    private final class Fixture: LoomEnvironment {
        var loomTimeZone: TimeZone { calendar?.timeZone ?? TimeZone(secondsFromGMT: 0)! }
        func localized(_ key: String) -> String { DateSelectorFlowTests.strings[key] ?? key }
        let today = 20 * 86400
        lazy var now = Double(today + 10 * 3600 + 30 * 60 + 15)
        var results: [Value] = []
        var calendar: Calendar?

        func moment(_ seconds: Int) -> Value {
            var local = calendar ?? Calendar(identifier: .gregorian)
            local.timeZone = loomTimeZone
            let date = Date(timeIntervalSince1970: Double(seconds))
            let start = Int(local.startOfDay(for: date).timeIntervalSince1970)
            let clock = local.dateComponents([.day, .hour, .minute, .second], from: date)
            let title = calendar == nil ? (start == today ? "Today" : "Day \(start / 86400)") : "Day \(clock.day!)"
            return [
                "start": .int(start), "title": .string(title),
                "today": .bool(local.isDate(date, inSameDayAs: Date(timeIntervalSince1970: now))),
                "hours": .int(clock.hour!), "minutes": .int(clock.minute!), "seconds": .int(clock.second!),
                "time": .string(String(format: "%02d:%02d", clock.hour!, clock.minute!)),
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
            update(["isSelf": false, "presence": ["status": "recently"]])
            return {}
        }
        libraries.implementSource("account.isPremium") { _, _, update in
            update(true)
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in fixture.results.append(args.first ?? .null) }
        LoomTelegramModules.register()
        let document = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        let metadata: [String: Value] = [
            "presentation": "modal", "analytics": "app.date_picker", "closeButton": true, "width": 330,
            "ready": "online", "returnKey": "primary", "buttonState": "button",
        ]
        for (key, value) in metadata { XCTAssertEqual(document.meta[key], value, key) }
        let runtime = LoomRustSession(document: document, environment: fixture, initialState: [
            "peer": false, "premium": false,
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
            for (hour, minute) in [(0, 30), (9, 0), (15, 0), (23, 30)] {
                let (fixture, unix, midnight) = try newYork(month, day - 2, 12)
                let runtime = try screen(fixture, start: midnight + 86400 + 15 * 3600)
                XCTAssertTrue(runtime.handle("dayPicked", [.int(unix(month, day, 0, 0))]))
                _ = runtime.flush()
                XCTAssertEqual(runtime.value(of: "time"), time(15, 0))
                try pickTime(time(hour, minute), in: runtime)
                XCTAssertEqual(runtime.value(of: "time"), time(hour, minute))
                XCTAssertEqual(runtime.value(of: "sendTitle"), .string(String(format: "Send on Day %d at %02d:%02d", day, hour, minute)))
                try tap(runtime, "send")
                XCTAssertEqual(fixture.results, [["date": .int(unix(month, day, hour, minute)), "period": .null]])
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
}
