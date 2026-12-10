import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIAssistantTaskFlowTests: XCTestCase {
    private static func task(_ status: String, seconds: Int = 45, result: Value = .null, title: String = "Digest") -> Value {
        .record([
            "id": .int(42), "title": .string(title), "status": .string(status),
            "seconds": .int(seconds), "chat": .string("assistant"), "result": result,
        ])
    }

    private static func detail(_ task: Value, prompt: String = "", started: Int = 100, ended: Value = .null, now: Int = 165,
                               attempts: Int = 1, transcript: [Value] = []) -> Value {
        .record([
            "task": task, "prompt": .string(prompt), "started": .int(started), "ended": ended, "now": .int(now),
            "attempts": .int(attempts), "transcript": .list(transcript),
        ])
    }

    private static func entry(_ kind: String, title: String = "", text: String = "", started: Int = 160, ended: Value = .null, seconds: Value = .null) -> Value {
        .record([
            "kind": .string(kind), "emoji": .string("🔎"), "title": .string(title), "text": .string(text),
            "started": .int(started), "ended": ended, "seconds": seconds,
        ])
    }

    private static func agentError(_ message: String) -> Value {
        .record(["kind": .string("agent"), "message": .string(message)])
    }

    private final class Calls {
        var requests: [Int] = []
        var cancelled: [Int] = []
        var deliverDetail: ((Value) -> Void)?
        var timers: [[Value]] = []
        var tick: ((Value) -> Void)?
        var markdown: [[String]] = []
        var durations: [Value] = []
        var actions: [(String, [Value])] = []
        var stop: LoomCall?
    }

    private final class Screen {
        let runtime: LoomRuntime
        let calls = Calls()

        init(status: String = "running") throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.task.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let calls = self.calls
            libraries.implementSource("ai.taskDetail") { args, _, update in
                let revision = args[0].asInt ?? -1
                calls.requests.append(revision)
                calls.deliverDetail = update
                return { calls.cancelled.append(revision) }
            }
            libraries.implementSource("time.tick") { args, call, update in
                calls.timers.append(args)
                if call.previous?[2] != args[2] { update(.int(0)) }
                calls.tick = args[3].isTruthy ? update : nil
                return { calls.tick = nil }
            }
            libraries.implementSource("ai.taskMarkdown") { args, _, update in
                let texts = args[0].asList?.map(\.text) ?? []
                calls.markdown.append(texts.filter { !$0.isEmpty })
                let content = texts.map { text -> Value in
                    let isLink = text == "[Docs](https://example.com)"
                    let span = Value.record(["text": .string("Docs"), "link": .string("https://example.com")])
                    return .record(["text": .string(isLink ? "Docs" : text), "spans": isLink ? .list([span]) : .null])
                }
                update(.list(content))
                return {}
            }
            libraries.implement("format.duration") { args in
                calls.durations.append(args[0])
                let seconds = args[0].asInt ?? 0
                return .string(String(format: "%d:%02d", seconds / 60, seconds % 60))
            }
            for name in ["ai.stopTask", "ui.info", "ui.done", "navigate.link"] {
                libraries.implementAction(name) { args, call in
                    calls.actions.append((name, args))
                    if name == "ai.stopTask" { calls.stop = call }
                }
            }

            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(doc.meta["presentation"], .string("modal"))
            XCTAssertEqual(doc.meta["width"], .int(420))
            XCTAssertEqual(doc.meta["closeButton"], .bool(true))
            XCTAssertEqual(doc.meta["button"], .string("AIAssistant.TaskController.Done"))
            let labels = [
                "Running": "Running · %1$@", "DoneIn": "Done in %1$@", "DidNotFinish": "Didn’t finish · %1$@",
                "StoppedAfter": "Stopped after %1$@", "Steps_other": "%1$d steps", "Attempt_other": "attempt %1$d",
                "StopTask": "Stop Task", "RetryTask": "Retry Task", "Task": "TASK", "Transcript": "TRANSCRIPT",
                "TranscriptSteps_other": "TRANSCRIPT · %1$d STEPS", "AgentStarting": "The agent is starting…",
                "NoSteps": "This run didn’t record any steps.", "Result": "RESULT", "WhatHappened": "WHAT HAPPENED",
            ]
            let environment = DefaultEnvironment(strings: Dictionary(uniqueKeysWithValues: labels.map { ("AIAssistant.TaskController." + $0.key, $0.value) }))
            runtime = LoomRuntime(document: doc, environment: environment, initialState: ["initialTask": task(status)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(detail: Value = .null, error: Value = .null, revision: Int? = nil) throws {
            let revision = try XCTUnwrap(revision ?? calls.requests.last)
            let deliver = try XCTUnwrap(calls.deliverDetail)
            deliver(.record(["revision": .int(revision), "detail": detail, "error": error]))
            _ = runtime.flush()
        }

        func find(_ id: String) -> Element? {
            _ = runtime.flush()
            runtime.realizeFixtureRows()
            func visit(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(visit).first
            }
            return visit(runtime.root)
        }

        func text(_ id: String? = nil) -> [String] {
            _ = runtime.flush()
            runtime.realizeFixtureRows()
            func collect(_ element: Element) -> [String] {
                (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(collect)
            }
            if let id { return find(id).map(collect) ?? [] }
            return collect(runtime.root)
        }

        func tap() throws {
            let row = try XCTUnwrap(find("task-action"))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func stopReply(_ error: Value) throws {
            try XCTUnwrap(calls.stop).send("stopResult", [error])
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }
    }

    func testLoadingAndInitialFailureKeepTheCallerTask() throws {
        let screen = try Screen(status: "failed")
        XCTAssertEqual(screen.calls.requests, [0])
        XCTAssertNotNil(screen.find("task-loading"))
        XCTAssertEqual(screen.text("task-header"), ["Digest", "Didn’t finish · 45s"])
        XCTAssertEqual(screen.text("task-action"), ["Retry Task"])
        try screen.update(error: Self.agentError("Dictator unavailable"))
        XCTAssertNil(screen.find("task-loading"))
        XCTAssertEqual(screen.text("task-error"), ["Dictator unavailable"])
        XCTAssertNil(screen.calls.tick)
        try screen.tap()
        XCTAssertEqual(screen.calls.actions.map { $0.0 }, ["ui.done"])
        XCTAssertEqual(screen.calls.actions.last?.1, [Self.task("failed")])
        XCTAssertEqual(screen.runtime.value(of: "stopRevision"), .int(0))
    }

    func testRunningPollsAndStopRefreshesOnceBeforeRetry() throws {
        let screen = try Screen()
        let entries = [
            Self.entry("status", title: "Starting", text: "", ended: .int(160), seconds: .int(0)),
            Self.entry("text", text: "Looking through chats"),
            Self.entry("tool", title: "Search", text: "Unread chats"),
            Self.entry("tool", title: "Read", ended: .int(162), seconds: .int(2)),
        ]
        let running = Self.task("running", result: .string("Partial result"))
        try screen.update(detail: Self.detail(running, prompt: "Summarize", attempts: 2, transcript: entries))
        XCTAssertEqual(screen.text("task-header"), ["Digest", "Running · 1:05 · 2 steps · attempt 2"])
        XCTAssertEqual(screen.text("task-action"), ["Stop Task"])
        XCTAssertEqual(screen.text("task-prompt"), ["Summarize"])
        XCTAssertEqual(screen.text("task-entry-0"), ["🔎", "Starting"])
        XCTAssertEqual(screen.text("task-entry-1"), ["Looking through chats"])
        XCTAssertEqual(screen.text("task-entry-2"), ["🔎", "Search", "Unread chats", "5s"])
        XCTAssertNil(screen.find("task-result"))
        XCTAssertEqual(screen.calls.markdown.last, ["Summarize", "Looking through chats"])
        XCTAssertEqual(screen.calls.timers.last, [.int(1500), .int(1), .int(0), .bool(true)])
        XCTAssertTrue(screen.calls.durations.contains(.int(65)))

        try XCTUnwrap(screen.calls.tick)(.int(1))
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.calls.requests, [0, 1])
        XCTAssertEqual(screen.calls.cancelled, [0])
        XCTAssertNil(screen.calls.tick)
        try screen.update(detail: Self.detail(running, now: 166, transcript: entries), revision: 0)
        XCTAssertEqual(screen.runtime.value(of: "pollArmed"), .bool(false))
        try screen.update(detail: Self.detail(running, now: 166, transcript: entries))
        XCTAssertEqual(screen.text("task-entry-2").last, "6s")

        try screen.tap()
        try screen.tap()
        XCTAssertEqual(screen.calls.actions.map { $0.0 }, ["ai.stopTask"])
        XCTAssertEqual(screen.calls.actions.last?.1, [.string("stopResult")])
        XCTAssertNotNil(screen.calls.tick)
        try screen.stopReply(Self.agentError("Could not stop"))
        XCTAssertEqual(screen.calls.actions.last?.0, "ui.info")
        XCTAssertEqual(screen.calls.actions.last?.1, [.string("Could not stop")])
        XCTAssertNotNil(screen.calls.tick)
        XCTAssertEqual(screen.runtime.value(of: "stopRevision"), .int(0))

        try screen.tap()
        try screen.stopReply(.null)
        XCTAssertEqual(screen.calls.requests, [0, 1, 2])
        XCTAssertEqual(screen.runtime.value(of: "stopRevision"), .int(1))
        let stopped = Self.task("stopped", seconds: 68, result: .string("Stopped by request"), title: "Updated digest")
        try screen.update(detail: Self.detail(stopped, ended: .int(168), transcript: entries))
        XCTAssertEqual(screen.text("task-header"), ["Updated digest", "Stopped after 1:08 · 2 steps"])
        XCTAssertEqual(screen.text("task-entry-2"), ["🔎", "Search", "Unread chats"])
        XCTAssertTrue(screen.text().contains("WHAT HAPPENED"))
        XCTAssertEqual(screen.text("task-result"), ["Stopped by request"])
        XCTAssertNil(screen.calls.tick)
        try screen.tap()
        XCTAssertEqual(screen.calls.actions.map { $0.0 }, ["ai.stopTask", "ui.info", "ai.stopTask", "ui.done"])
        XCTAssertEqual(screen.calls.actions.last?.1, [stopped])
        XCTAssertEqual(screen.runtime.value(of: "stopping"), .bool(false))
    }

    func testFinishedResultLinkAndDone() throws {
        let screen = try Screen(status: "finished")
        let result = "[Docs](https://example.com)"
        let finished = Self.task("finished", seconds: 3601, result: .string(result))
        try screen.update(detail: Self.detail(finished))
        XCTAssertEqual(screen.text("task-header"), ["Digest", "Done in 60:01"])
        XCTAssertNil(screen.find("task-prompt"))
        XCTAssertEqual(screen.text("task-empty"), ["This run didn’t record any steps."])
        XCTAssertTrue(screen.text().contains("RESULT"))
        let link = try XCTUnwrap(screen.find("task-result"))
        XCTAssertEqual(LoomSpans.plainText(link.style.spans), "Docs")
        screen.runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string("https://example.com")])
        XCTAssertTrue(screen.runtime.handle("primary"))
        XCTAssertEqual(screen.calls.actions.map { $0.0 }, ["navigate.link", "ui.done"])
        XCTAssertEqual(screen.calls.actions[0].1, [.string("https://example.com")])
        XCTAssertEqual(screen.calls.actions[1].1, [])
        XCTAssertEqual(screen.runtime.value(of: "detail"), Self.detail(finished))
    }
}
