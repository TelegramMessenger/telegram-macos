import XCTest
import LoomCore
import LoomTelegram

final class VideoChatScheduleFlowTests: XCTestCase {
    private final class Fixture {
        var calendar = Calendar(identifier: .gregorian)
        var now = 0
        var results: [Value] = []

        init(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) throws {
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
            now = unix(month, day, hour, minute)
        }

        func unix(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Int {
            Int(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!.timeIntervalSince1970)
        }

        func moment(_ seconds: Double) -> Value {
            let date = Date(timeIntervalSince1970: seconds)
            let clock = calendar.dateComponents([.day, .hour, .minute, .second], from: date)
            return [
                "start": .int(Int(calendar.startOfDay(for: date).timeIntervalSince1970)), "title": .string("Day \(clock.day!)"),
                "today": .bool(calendar.isDate(date, inSameDayAs: Date(timeIntervalSince1970: Double(now)))),
                "hours": .int(clock.hour!), "minutes": .int(clock.minute!), "seconds": .int(clock.second!), "time": .null,
            ]
        }
    }

    private func screen(_ fixture: Fixture, scheduleDate: Int = 0) throws -> LoomRustSession {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("app.dateMoment") { args in fixture.moment(args[0].asDouble ?? 0) }
        libraries.implement("app.now") { _ in .double(Double(fixture.now)) }
        libraries.implementSource("time.now") { _, _, update in
            update(.int(fixture.now))
            return {}
        }
        libraries.implementSource("calls.displayAs") { _, _, update in
            update(["ready": true, "account": ["id": "10", "user": ["firstName": "Alice"]], "peers": []])
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in fixture.results.append(args.first ?? .null) }
        LoomTelegramModules.register()
        let document = try compileFeatureLoom(featureLoomFile("CallsUI/Sources/CallsUI/Loom/calls.displayas.loom"), libraries: libraries)
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(), initialState: [
            "canBeScheduled": true, "schedule": true, "selected": "10", "scheduleDate": .int(scheduleDate),
        ], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func pickDay(_ date: Int, in runtime: LoomRustSession) {
        XCTAssertTrue(runtime.handle("scheduleDayPicked", [.int(date)]))
        _ = runtime.flush()
    }

    private func pickTime(_ hour: Int, _ minute: Int, in runtime: LoomRustSession) throws {
        let field = try XCTUnwrap(runtime.fixtureElement("schedule-time"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [time(hour, minute)])
        _ = runtime.flush()
    }

    private func time(_ hour: Int, _ minute: Int) -> Value {
        ["hours": .int(hour), "minutes": .int(minute), "seconds": 0]
    }

    private func expect(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ fixture: Fixture, _ runtime: LoomRustSession, line: UInt = #line) {
        var texts: [String] = []
        runtime.root.forEachDescendant { texts.append($0.style.text) }
        XCTAssertTrue(texts.contains("Day \(day)"), "\(texts)", line: line)
        XCTAssertEqual(runtime.fixtureElement("schedule-time")?.style.markers, time(hour, minute), line: line)
        XCTAssertEqual(runtime.value(of: "scheduleDate")?.asDouble, Double(fixture.unix(month, day, hour, minute)), line: line)
    }

    func testClockChangeDaysKeepThePickedTime() throws {
        for (month, day) in [(3, 14), (11, 7)] {
            let fixture = try Fixture(month, day - 2)
            let runtime = try screen(fixture, scheduleDate: fixture.unix(month, day - 1, 23, 30))
            pickDay(fixture.unix(month, day), in: runtime)
            expect(month, day, 23, 30, fixture, runtime)
            for (hour, minute) in [(0, 30), (15, 0), (23, 30)] {
                try pickTime(hour, minute, in: runtime)
                expect(month, day, hour, minute, fixture, runtime)
            }
            pickDay(fixture.unix(month, day + 1), in: runtime)
            expect(month, day + 1, 23, 30, fixture, runtime)
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertEqual(fixture.results, [["peerId": "10", "scheduleDate": .int(fixture.unix(month, day + 1, 23, 30))]])
        }
    }

    func testSkippedHourMovesForward() throws {
        let fixture = try Fixture(3, 12)
        let runtime = try screen(fixture, scheduleDate: fixture.unix(3, 13, 2, 30))
        pickDay(fixture.unix(3, 14), in: runtime)
        expect(3, 14, 3, 30, fixture, runtime)
        try pickTime(2, 45, in: runtime)
        expect(3, 14, 3, 45, fixture, runtime)
    }

    func testPastTimeOnClockChangeDaysStaysToday() throws {
        for (month, day, hour, minute, expected) in [(3, 14, 23, 59, (22, 0)), (11, 7, 23, 20, (23, 21))] {
            let fixture = try Fixture(month, day, hour, minute)
            let runtime = try screen(fixture, scheduleDate: fixture.unix(month, day + 1, 22))
            pickDay(fixture.unix(month, day), in: runtime)
            expect(month, day, expected.0, expected.1, fixture, runtime)
        }
    }
}
