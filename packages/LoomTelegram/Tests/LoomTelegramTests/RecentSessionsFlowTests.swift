import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

/*
 Legacy RecentSessionsController behaviour, each covered below:
 1. The list follows activeSessionsContext.state and the renamed device name (sessions.list source).
 2. "This device" header with a Rename item opens Rename Device from the current session title.
 3. Tapping the current session opens its details modal.
 4. "Terminate all other sessions" asks RecentSessions.Confirm.TerminateOthers first, then terminates with progress.
 5. Terminate errors: freshReset shows RecentSessions.Error.FreshReset, generic shows UnknownError.
 6. With more than one session: incomplete login attempts (header, rows, description) when present, then active sessions, then the auto-terminate selector.
 7. Tapping any other session opens its details modal.
 8. The auto-terminate selector opens a menu of 1 week, 1, 3, 6 months and 1 year; a pick sets the TTL in days, and a failure reloads and shows UnknownError.
 9. Opened with focus on autoTerminate, the TTL row is revealed.
 10. Scrolling to the end loads more sessions.
 11. With a single session only the current card and its description are shown.
 */
final class RecentSessionsFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: Value...) {
            self.name = name
            self.args = args
        }

        init(_ name: String, args: [Value]) {
            self.name = name
            self.args = args
        }
    }

    private final class Flow {
        let runtime: LoomRuntime
        var calls: [Call] = []
        var push: ((Value) -> Void)?

        init(focus: String = "") throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("SessionsUI/Sources/SessionsUI/Loom/settings.sessions.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
            XCTAssertEqual(document.meta["analytics"], .string("settings.devices"))
            XCTAssertNil(document.meta["presentation"])

            let environment = try englishFlowEnvironment()
            for unit in ["Day", "Week", "Month", "Year"] {
                environment.strings["Timer." + unit + "s_one"] = "%d " + unit.lowercased()
            }
            runtime = LoomRuntime(document: document, environment: environment, initialState: ["focus": .string(focus)], libraries: libraries, trust: .app)
            libraries.implementSource("sessions.list") { [weak self] args, _, update in
                self?.calls.append(Call("sessions.list", args: args))
                self?.push = update
                return { [weak self] in
                    self?.push = nil
                }
            }
            for name in ["sessions.preview", "sessions.rename", "sessions.terminateOthers", "sessions.setTtl", "sessions.loadMore", "ui.confirm", "ui.info", "ui.menu", "ui.reveal"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append(Call(name, args: args))
                }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            XCTAssertTrue(runtime.handle("appear"))
            _ = runtime.flush()
        }

        static func session(_ id: String, current: Bool = false, title: String = "Device", displayTitle: String? = nil) -> Value {
            .record(["id": .string(id), "icon": .string("sessionIcon:\(id):c"), "title": .string(title), "displayTitle": displayTitle.map(Value.string) ?? .null, "app": .string("Telegram 12.1, macOS 26.1"), "location": .string("192.0.2.1 Canada"), "date": .string(current ? "" : "Nov 20"), "current": .bool(current)])
        }

        static let options: Value = .list(zip([7, 30, 90, 180, 365], ["1 week", "1 month", "3 months", "6 months", "1 year"]).map {
            .record(["title": .string($0.1), "id": .int($0.0)])
        })

        func publish(current: Value = Flow.session("0", current: true, title: "MacBook Pro"), incomplete: [Value] = [], others: [Value] = [], hasOthers: Bool = true, ttlDays: Int = 180) throws {
            try XCTUnwrap(push)(.record([
                "loaded": .bool(true), "current": current, "incomplete": .list(incomplete), "others": .list(others),
                "hasOthers": .bool(hasOthers), "ttlDays": .int(ttlDays),
            ]))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            runtime.realizeFixtureRows()
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func texts() -> [String] {
            runtime.realizeFixtureRows()
            var result: [String] = []
            runtime.root.forEachDescendant { if !$0.style.text.isEmpty { result.append($0.style.text) } }
            return result
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: Value...) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }
    }

    func testSingleSessionShowsOnlyCurrentCard() throws {
        let flow = try Flow()
        XCTAssertNotNil(flow.element("session-skeleton-current"))
        XCTAssertNotNil(flow.element("session-skeleton-0"))
        XCTAssertTrue(try XCTUnwrap(flow.element("terminateOthers")).style.disabled)
        try flow.tap("terminateOthers")
        XCTAssertEqual(flow.calls, [Call("sessions.list")])
        try flow.publish(others: [], hasOthers: false)
        XCTAssertNil(flow.element("session-skeleton-current"))
        XCTAssertNotNil(flow.element("0"))
        XCTAssertEqual(flow.element("currentTitle")?.style.text, "MacBook Pro")
        XCTAssertNotNil(flow.element("terminateOthers"))
        XCTAssertNil(flow.element("ttl"))
        XCTAssertFalse(flow.texts().contains("ACTIVE SESSIONS"))
        XCTAssertTrue(flow.texts().contains("Logs out all devices except for this one."))
        XCTAssertEqual(flow.calls, [Call("sessions.list")])
    }

    func testSectionsAndRowTaps() throws {
        let flow = try Flow()
        try flow.publish(incomplete: [Flow.session("11")], others: [Flow.session("21"), Flow.session("22")])
        let texts = flow.texts()
        XCTAssertTrue(texts.contains("INCOMPLETE LOGIN ATTEMPTS"))
        XCTAssertTrue(texts.contains("These devices have no access to your account. The code was entered correctly, but no correct password was given."))
        XCTAssertTrue(texts.contains("ACTIVE SESSIONS"))
        XCTAssertTrue(texts.contains("AUTOMATICALLY TERMINATE OLD SESSIONS"))
        XCTAssertTrue(texts.contains("6 months"))
        XCTAssertNotNil(flow.element("11"))
        try flow.tap("0")
        try flow.tap("11")
        try flow.tap("22")
        try flow.tap("rename")
        try flow.publish(current: Flow.session("0", current: true, title: "Studio Mac"), others: [Flow.session("21")])
        XCTAssertEqual(flow.element("currentTitle")?.style.text, "Studio Mac")
        XCTAssertNil(flow.element("11"))
        XCTAssertFalse(flow.texts().contains("INCOMPLETE LOGIN ATTEMPTS"))
        XCTAssertEqual(flow.calls, [
            Call("sessions.list"),
            Call("sessions.preview", .string("0")),
            Call("sessions.preview", .string("11")),
            Call("sessions.preview", .string("22")),
            Call("sessions.rename", .string("currentTitle")),
        ])
    }

    func testSessionDatesAndAutoTerminationPeriods() throws {
        let flow = try Flow()
        let periods = [
            (0, "0 seconds"), (1, "1 day"), (6, "6 days"), (7, "1 week"), (27, "3 weeks"),
            (28, "1 month"), (30, "1 month"), (90, "3 months"), (180, "6 months"),
            (364, "13 months"), (365, "1 year"), (729, "1 year"), (730, "2 years"),
        ]
        for (days, expected) in periods {
            try flow.publish(others: [Flow.session("1")], ttlDays: days)
            let row = try XCTUnwrap(flow.element("ttl"))
            var texts: [String] = []
            row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertEqual(texts.last, expected, "TTL in days: \(days)")
        }
        for (id, date) in [("0", "online"), ("1", "Nov 20")] {
            let row = try XCTUnwrap(flow.element(id))
            var texts: [String] = []
            row.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertEqual(texts.last, date)
            XCTAssertEqual(row.style.accessibilityHelp, "Telegram 12.1, macOS 26.1, 192.0.2.1 Canada, " + date)
        }
    }

    func testRenamedDeviceShowsTheAnimatedFrameAndSpeaksTheNewName() throws {
        let flow = try Flow()
        try flow.publish(current: Flow.session("0", current: true, title: "Studio Mac", displayTitle: "Studio A5Z"))
        XCTAssertEqual(flow.element("currentTitle")?.style.text, "Studio A5Z")
        XCTAssertEqual(flow.element("0")?.style.accessibilityLabel, "Studio Mac")
    }

    func testTerminateOthersAsksFirstAndReportsErrors() throws {
        let flow = try Flow()
        try flow.publish(others: [Flow.session("21")])
        try flow.tap("terminateOthers")
        XCTAssertEqual(flow.calls.last?.name, "ui.confirm")
        XCTAssertEqual(Array(flow.calls.last?.args.prefix(3) ?? []), [.string("terminateOthersConfirmed"), .null, .string("Are you sure you want to terminate all other sessions?")])
        XCTAssertFalse(flow.calls.contains { $0.name == "sessions.terminateOthers" })
        flow.event("terminateOthersConfirmed")
        flow.event("terminated", .string("success"))
        flow.event("terminateOthersConfirmed")
        flow.event("terminated", .string("freshReset"))
        flow.event("terminateOthersConfirmed")
        flow.event("terminated", .string("error"))
        XCTAssertEqual(Array(flow.calls.dropFirst(2)), [
            Call("sessions.terminateOthers", .string("terminated")),
            Call("sessions.terminateOthers", .string("terminated")),
            Call("ui.info", .string("For security reasons, you can't terminate older sessions from a device that you've just connected. Please use an earlier connection or wait for a few hours.")),
            Call("sessions.terminateOthers", .string("terminated")),
            Call("ui.info", .string("An error occurred, please try again later.")),
        ])
    }

    func testAutoTerminateMenuSetsDaysAndReportsFailure() throws {
        let flow = try Flow()
        try flow.publish(others: [Flow.session("21")])
        try flow.tap("ttl")
        flow.event("ttlPicked", .int(180))
        flow.event("ttlUpdated", .string("success"))
        flow.event("ttlPicked", .int(7))
        flow.event("ttlUpdated", .string("error"))
        XCTAssertEqual(flow.calls, [
            Call("sessions.list"),
            Call("ui.menu", .string("ttlPicked"), Flow.options),
            Call("sessions.setTtl", .string("ttlUpdated"), .int(180)),
            Call("sessions.setTtl", .string("ttlUpdated"), .int(7)),
            Call("ui.info", .string("An error occurred, please try again later.")),
        ])
    }

    func testFocusRevealsTtlAndScrollEndLoadsMore() throws {
        let flow = try Flow(focus: "ttl")
        try flow.publish(others: [Flow.session("21")])
        flow.event("loadMore", [.string("list")])
        XCTAssertEqual(flow.calls.first?.name, "sessions.list")
        XCTAssertEqual(flow.calls.dropFirst().first, Call("ui.reveal", .string("ttl")))
        XCTAssertEqual(flow.calls.last, Call("sessions.loadMore"))

        let plain = try Flow()
        XCTAssertFalse(plain.calls.contains { $0.name == "ui.reveal" })
    }
}
