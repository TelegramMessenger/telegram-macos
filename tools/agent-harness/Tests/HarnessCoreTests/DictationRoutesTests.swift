import XCTest
@testable import HarnessCore

final class DictationRoutesTests: XCTestCase {
    let ms = DictationClock.millisecond

    func body(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    func testRoutesParseTheirBodies() {
        XCTAssertEqual(try DictationRoute.parse(method: "GET", path: "/v1/dictation/status", body: Data()).get(), .status)
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/diagnostics", body: body(["on": true])).get(), .diagnostics(true))
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/start", body: Data()).get(), .start)
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/stop", body: Data("\n".utf8)).get(), .stop)
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/cancel", body: Data()).get(), .cancel)
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/press", body: body(["action": "down"])).get(), .press(down: true))
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/press", body: body(["action": "up"])).get(), .press(down: false))
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/feed", body: body(["path": "/tmp/a.wav"])).get(), .feed(path: "/tmp/a.wav"))
    }

    func testBadRoutesAndBodiesAreRejected() {
        func status(_ method: String, _ path: String, _ data: Data = Data()) -> Int? {
            if case .failure(let error) = DictationRoute.parse(method: method, path: path, body: data) {
                return error.status
            }
            return nil
        }
        XCTAssertEqual(status("GET", "/v1/dictation/nope"), 404)
        XCTAssertEqual(status("POST", "/v1/dictation/status"), 404)
        XCTAssertEqual(status("GET", "/v1/dictation/start"), 404)
        XCTAssertEqual(status("POST", "/v1/dictation/press", body(["action": "hold"])), 400)
        XCTAssertEqual(status("POST", "/v1/dictation/diagnostics", body(["on": "yes"])), 400)
        XCTAssertEqual(status("POST", "/v1/dictation/feed", body([:])), 400)
        XCTAssertEqual(status("POST", "/v1/dictation/start", Data("[1]".utf8)), 400)
        XCTAssertTrue(DictationRoute.handles("/v1/dictation/status"))
        XCTAssertFalse(DictationRoute.handles("/v1/dictationx"))
    }

    func testEveryRouteAnswers404WithoutAHandlerOrWhenTheAppSaysUnavailable() {
        let hook = DictationRouteHook()
        XCTAssertEqual(hook.respond(method: "GET", path: "/v1/dictation/status", body: Data()).0, 404)
        XCTAssertEqual(hook.respond(method: "POST", path: "/v1/dictation/start", body: Data()).0, 404)
        hook.handler = { _ in nil }
        XCTAssertEqual(hook.respond(method: "POST", path: "/v1/dictation/press", body: body(["action": "down"])).0, 404)
        hook.handler = { route in route == .status ? (200, ["ok": true]) : nil }
        XCTAssertEqual(hook.respond(method: "GET", path: "/v1/dictation/status", body: Data()).0, 200)
        XCTAssertEqual(hook.respond(method: "POST", path: "/v1/dictation/press", body: body(["action": "sideways"])).0, 400)
    }

    func testTelegramReportsWhereTheDucksBeakIs() {
        let shown = body(["pid": 42, "shown": true, "open": false, "mouth": [500.5, 300], "screen": [0, 0, 1440, 900]])
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: shown, now: 7).get(), .duck(DictationDuckReport(pid: 42, shown: true, open: false, mouth: CGPoint(x: 500.5, y: 300), screen: CGRect(x: 0, y: 0, width: 1440, height: 900), at: 7)))
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: body(["pid": 42, "shown": false]), now: 8).get(), .duck(DictationDuckReport(pid: 42, shown: false, open: false, mouth: .zero, screen: .zero, at: 8)))
        for bad: [String: Any] in [["shown": true], ["pid": 0, "shown": false], ["pid": 42, "shown": true, "mouth": [1, 2]], ["pid": 42, "shown": true, "mouth": [1], "screen": [0, 0, 10, 10]], ["pid": 42, "shown": true, "mouth": [1, 2], "screen": [0, 0, 0, 10]]] {
            guard case .failure(let error) = DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: body(bad)) else {
                return XCTFail("\(bad) is not a duck")
            }
            XCTAssertEqual(error.status, 400)
        }
        XCTAssertEqual(DictationRouteHook().respond(method: "POST", path: "/v1/dictation/duck", body: body(["pid": 42, "shown": false])).0, 200, "the duck is recorded even before dictation has started")
        XCTAssertEqual(DictationRouteHook().respond(method: "POST", path: "/v1/dictation/duck", body: body(["pid": 42])).0, 400, "and a malformed report is told so")
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: body(["pid": 42, "shown": true, "mouth": [1, 2], "screen": [0, 0, 10, 10]]), now: 1).get(), .duck(DictationDuckReport(pid: 42, shown: true, open: false, mouth: CGPoint(x: 1, y: 2), screen: CGRect(x: 0, y: 0, width: 10, height: 10), at: 1)), "a report without open means a closed chat")
    }

    func testWordsLeaveFromTheDuckOnlyWhenItIsOnTheCaretsScreenWithItsChatClosed() {
        let board = DictationDuckBoard()
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let monitor = CGRect(x: 1440, y: 0, width: 2560, height: 1440)
        let caret = CGRect(x: 600, y: 400, width: 2, height: 18)
        let everyone: (Int32) -> Bool = { _ in true }
        XCTAssertNil(board.mouth(toward: caret, now: 10, alive: everyone))
        board.record(DictationDuckReport(pid: 1, shown: true, open: false, mouth: CGPoint(x: 1300, y: 120), screen: laptop, at: 10))
        XCTAssertEqual(board.mouth(toward: caret, now: 11, alive: everyone), CGPoint(x: 1300, y: 120))
        XCTAssertNil(board.mouth(toward: caret.offsetBy(dx: 1500, dy: 0), now: 11, alive: everyone), "a caret on another display keeps the flight from the pill")
        board.record(DictationDuckReport(pid: 3, shown: true, open: false, mouth: CGPoint(x: -50, y: 120), screen: laptop, at: 12))
        XCTAssertNil(board.mouth(toward: caret, now: 12, alive: everyone), "a beak reported outside its own screen isn't used")
        board.record(DictationDuckReport(pid: 3, shown: false, open: false, mouth: .zero, screen: .zero, at: 12))
        XCTAssertNil(board.mouth(toward: caret, now: 11, alive: { $0 != 1 }), "a Telegram that quit has no duck")
        XCTAssertNil(board.mouth(toward: caret, now: 10 + DictationDuckBoard.lifetime, alive: everyone), "a duck that stopped reporting is forgotten")

        board.record(DictationDuckReport(pid: 1, shown: true, open: true, mouth: CGPoint(x: 1300, y: 120), screen: laptop, at: 20))
        XCTAssertNil(board.mouth(toward: caret, now: 21, alive: everyone), "with the assistant's chat open the words fly as before")

        board.record(DictationDuckReport(pid: 1, shown: false, open: false, mouth: .zero, screen: .zero, at: 30))
        board.record(DictationDuckReport(pid: 2, shown: true, open: false, mouth: CGPoint(x: 2000, y: 300), screen: monitor, at: 29))
        XCTAssertEqual(board.mouth(toward: CGRect(x: 1800, y: 500, width: 2, height: 18), now: 31, alive: everyone), CGPoint(x: 2000, y: 300), "a second Telegram still showing its duck is used when the first hid its own")
        XCTAssertTrue(DictationDuckBoard.isAlive(getpid()))
    }

    func testTheDuckIsToldWhenWordsLeaveItsBeakSoItCanOpenIt() throws {
        let board = DictationDuckBoard()
        XCTAssertEqual(board.cues(after: -1, wait: 5).sequence, 0, "a first call only learns where the queue is")
        let start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            board.cue(.words, count: 3, every: 0.04, at: ProcessInfo.processInfo.systemUptime)
        }
        let first = board.cues(after: 0, wait: 5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "a waiting call returns as soon as words leave")
        XCTAssertEqual(first.sequence, 1)
        XCTAssertEqual(first.cues.map(\.kind), [.words])
        XCTAssertEqual(first.cues.first?.count, 3)
        let quiet = Date()
        XCTAssertEqual(board.cues(after: 1, wait: 0.2).cues, [])
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(quiet), 0.15, "with nothing to say it waits")
        board.cue(.smile, at: 100)
        XCTAssertEqual(board.cues(after: 1, wait: 0, now: { 101 }).cues.map(\.kind), [.smile])
        XCTAssertEqual(board.cues(after: 1, wait: 0, now: { 100 + DictationDuckBoard.cueLifetime + 1 }).cues, [], "a cue the duck learns too late is dropped")
        XCTAssertEqual(board.cues(after: 50, wait: 5).sequence, 2, "a Telegram that saw a restarted Dictator's older numbers starts over")

        let tinted = body(["pid": 7, "shown": true, "mouth": [1, 2], "screen": [0, 0, 10, 10], "tint": [0.36, 0.85, 0.92]])
        guard case .duck(let report) = try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: tinted).get() else {
            return XCTFail("a tinted duck parses")
        }
        XCTAssertEqual(report.tint, DictationRGB(0.36, 0.85, 0.92))
        guard case .duck(let plain) = try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck", body: body(["pid": 7, "shown": true, "mouth": [1, 2], "screen": [0, 0, 10, 10], "tint": [2, 0, 0]])).get() else {
            return XCTFail("a duck with a bad tint still parses")
        }
        XCTAssertNil(plain.tint)
        XCTAssertEqual(try DictationRoute.parse(method: "POST", path: "/v1/dictation/duck/cues", body: body(["after": 3, "wait": 600])).get(), .duckCues(after: 3, wait: DictationDuckBoard.longestWait))
        XCTAssertEqual(DictationRouteHook().respond(method: "POST", path: "/v1/dictation/duck/cues", body: body([:])).0, 400)
        let warm = DictationFlightTint.tone(1, base: DictationRGB(1, 0.8, 0.18))
        let cool = DictationFlightTint.tone(0.3, base: DictationRGB(1, 0.8, 0.18))
        XCTAssertGreaterThan(warm.blue, cool.blue, "a hotter word whitens toward the duck's lightest tone")
        XCTAssertEqual(cool.red, 1, accuracy: 0.05)
    }

    func testDiagnosticsTurnThemselvesOffAfterThirtyMinutesAndKeepTranscriptsOnlyWhileOn() {
        var now = Date(timeIntervalSince1970: 1_000)
        let diagnostics = DictationDiagnostics { now }
        diagnostics.note(transcript: "before")
        XCTAssertFalse(diagnostics.isOn)
        XCTAssertNil(diagnostics.transcript)
        XCTAssertEqual(diagnostics.set(true), now.addingTimeInterval(30 * 60))
        diagnostics.note(transcript: "hello")
        XCTAssertEqual(diagnostics.transcript, "hello")
        now = now.addingTimeInterval(29 * 60)
        XCTAssertTrue(diagnostics.isOn)
        now = now.addingTimeInterval(61)
        XCTAssertFalse(diagnostics.isOn)
        XCTAssertNil(diagnostics.transcript)
        diagnostics.set(true)
        XCTAssertNil(diagnostics.transcript)
        diagnostics.note(transcript: "again")
        diagnostics.set(false)
        XCTAssertNil(diagnostics.transcript)
    }

    func testStatusJSONHasEveryKeyAndTheTranscriptOnlyWithDiagnostics() throws {
        var report = DictationStatusReport()
        report.microphone.running = true
        report.microphone.device = "Studio Display Microphone"
        report.microphone.starts = 1
        report.microphone.restarts = 2
        report.microphone.configChanges = 5
        report.engine = "SpeechTranscriber"
        report.locales = ["en-GB"]
        report.lastOutcome = "pasted"
        report.lastCharacters = 19
        let keys: Set<String> = ["enabled", "readiness", "onboardingStep", "tapsLive", "micRunning", "micDevice", "micFormat", "micStarts", "micRestarts", "micRebuilds", "micGaps", "configChanges", "engine", "fallback", "locales", "lastLanguage", "lastOutcome", "lastReason", "lastCharacters", "sessions", "sessionPhase", "diagnostics", "hudFramesDrawn", "hudFramesSkipped", "hudInFlight", "hudReveals", "menuRecordings"]
        let off = report.json(transcript: "secret")
        XCTAssertEqual(Set(off.keys), keys)
        XCTAssertNil(off["lastTranscript"])
        XCTAssertTrue(off["fallback"] is NSNull)
        XCTAssertEqual(off["micDevice"] as? String, "Studio Display Microphone")
        XCTAssertEqual(off["micRestarts"] as? Int, 2)
        XCTAssertEqual(off["lastCharacters"] as? Int, 19)
        report.diagnostics = true
        let on = report.json(transcript: "hello there")
        XCTAssertEqual(Set(on.keys), keys.union(["lastTranscript"]))
        XCTAssertEqual(on["lastTranscript"] as? String, "hello there")
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: on))
        XCTAssertTrue(report.json(transcript: nil)["lastTranscript"] is NSNull)
    }

    func testStatusNamesReadinessPhasesAndReasons() {
        XCTAssertEqual(DictationStatusReport.readinessName(.off), "off")
        XCTAssertEqual(DictationStatusReport.readinessName(.ready), "ready")
        XCTAssertEqual(DictationStatusReport.readinessName(.needsSetup([.microphone, .accessibility])), "needsSetup:microphone,accessibility")
        XCTAssertEqual(DictationStatusReport.phase(DictationSessionMachine()), "idle")
        var machine = DictationSessionMachine(plan: DictationEnginePlan(primary: .speechTranscriber, locale: "en-US"))
        _ = machine.handle(.menuStart(at: DictationClock.second))
        XCTAssertNotEqual(DictationStatusReport.phase(machine), "idle")
        XCTAssertEqual(DictationStatusReport.reason(.failed("The microphone stopped.")), "The microphone stopped.")
        XCTAssertEqual(DictationStatusReport.reason(.inserted(.skipped("secure"))), "secure")
        XCTAssertNil(DictationStatusReport.reason(.inserted(.pasted)))
    }

    func testAnInjectedOptionPressDrivesTheGestureLikeTheTap() {
        let binding = ShortcutBinding.option
        let down = DictationPressInputs.inputs(for: binding, down: true)
        let up = DictationPressInputs.inputs(for: binding, down: false)
        XCTAssertEqual(down, [.flags(ShortcutFlags.option | ShortcutFlags.leftOption)])
        XCTAssertEqual(up, [.flags(0)])
        var gesture = DictationGesture(configuration: DictationGesture.Configuration(binding: binding, mode: .holdOrDoubleTap))
        let t0 = 10 * DictationClock.second
        let started = down.compactMap { gesture.process($0, at: t0) }
        XCTAssertEqual(started, [.start])
        let finished = up.compactMap { gesture.process($0, at: t0 + 600 * ms) }
        XCTAssertEqual(finished, [.finish])
        XCTAssertFalse(gesture.isRecording)
    }

    func testAnInjectedKeyShortcutPressesItsModifiersAndKey() {
        let binding = ShortcutBinding(modifiers: ShortcutModifiers(control: .either, option: .right), keyCode: ShortcutKeys.space, keyLabel: "Space")
        let flags = ShortcutFlags.control | ShortcutFlags.leftControl | ShortcutFlags.option | ShortcutFlags.rightOption
        XCTAssertEqual(DictationPressInputs.inputs(for: binding, down: true), [.flags(flags), .key(code: ShortcutKeys.space, down: true, flags: flags)])
        XCTAssertEqual(DictationPressInputs.inputs(for: binding, down: false), [.key(code: ShortcutKeys.space, down: false, flags: flags), .flags(0)])
        XCTAssertTrue(binding.matchesKeyPress(code: ShortcutKeys.space, flags: flags))
        var gesture = DictationGesture(configuration: DictationGesture.Configuration(binding: binding, mode: .hold))
        let t0 = 20 * DictationClock.second
        XCTAssertEqual(DictationPressInputs.inputs(for: binding, down: true).compactMap { gesture.process($0, at: t0) }, [.start])
        XCTAssertEqual(DictationPressInputs.inputs(for: binding, down: false).compactMap { gesture.process($0, at: t0 + 800 * ms) }, [.finish])
    }

    func testFeedDecodesAFileToSixteenKilohertzAndChunksIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-feed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("tone.wav")
        let tone = (0..<8_000).map { Float(sin(Double($0) * 0.1) * 0.5) }
        try DictationClip.wav(tone).write(to: url)
        let samples = try DictationFeedPlan.decode(path: url.path).get()
        XCTAssertEqual(samples.count, 8_000)
        XCTAssertEqual(samples[100], tone[100], accuracy: 0.001)
        let chunks = DictationFeedPlan.chunks(samples)
        XCTAssertEqual(chunks.count, 5)
        XCTAssertEqual(chunks.map(\.count).reduce(0, +), 8_000)
        XCTAssertEqual(DictationFeedPlan.silence(DictationFeedPlan.preRoll).map(\.count).reduce(0, +), 8_000)
        if case .failure(let error) = DictationFeedPlan.decode(path: directory.appendingPathComponent("missing.wav").path) {
            XCTAssertEqual(error.status, 422)
        } else {
            XCTFail("a missing file decoded")
        }
    }
}
