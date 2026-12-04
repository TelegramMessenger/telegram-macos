import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AIAssistantAutomationFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header with the automation's badge, title and schedule (repeat intervals formatted as legacy)",
        "Pause / Resume toggles the automation (pauseAutomation); the row changes only after success, a failure shows the error alert",
        "Delete asks for confirmation, then removes it (removeAutomation) and closes only after success; a failure shows the error alert",
        "the optional instructions and last run sections, with their links opened",
        "Done and the header close button close the modal",
    ]

    private final class Calls {
        var actions: [(name: String, args: [Value])] = []
        var replies: [String: LoomCall] = [:]
        var markdown: [Value] = []
        var dates: [Value] = []
    }

    private final class Screen {
        let runtime: LoomRuntime
        let calls = Calls()

        init(kind: String = "schedule", paused: Bool = false, minutes: Int = 1440, nextRun: Value = .int(1_800_000_000), instructions: String = "", lastRun: String = "") throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.automation.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let calls = self.calls
            for name in ["ui.confirm", "ai.setAutomationPaused", "ai.deleteAutomation", "ui.info", "ui.done", "navigate.link"] {
                libraries.implementAction(name) { args, call in
                    calls.actions.append((name, args))
                    if let event = args.first?.asString { calls.replies[event] = call }
                }
            }
            libraries.implement("format.dateTime") { args in
                calls.dates.append(args[0])
                return .string("Tomorrow at 9:00 AM")
            }
            libraries.implementSource("ai.automationMarkdown") { args, _, update in
                calls.markdown.append(args[0])
                let span = Value.record(["text": .string("Docs"), "link": .string("https://example.com")])
                if args[0].text == "[Docs](https://example.com)" {
                    update(.record(["text": .string("Docs"), "spans": .list([span])]))
                } else {
                    update(.record(["text": args[0], "spans": .null]))
                }
                return {}
            }
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
            XCTAssertEqual(doc.meta["presentation"], .string("modal"))
            XCTAssertEqual(doc.meta["width"], .int(420))
            XCTAssertEqual(doc.meta["closeButton"], .bool(true))
            XCTAssertEqual(doc.meta["button"], .string("AIAssistant.AutomationController.Done"))
            let labels = [
                "WatchTitle": "Watch %1$@", "Paused": "Paused", "NextRunDate": "Next run %1$@",
                "Pause": "Pause", "Resume": "Resume", "Delete": "Delete", "DeleteAutomation": "Delete Automation",
                "StopRunning": "\"%1$@\" will stop running.", "Repeats": "Repeats", "NextRun": "Next Run",
                "Once": "Once", "EveryDay": "Every day", "EveryHour": "Every hour",
                "EveryDays_other": "Every %1$d days", "EveryHours_other": "Every %1$d hours", "EveryMinutes_other": "Every %1$d min",
            ]
            let environment = DefaultEnvironment(strings: Dictionary(uniqueKeysWithValues: labels.map { ("AIAssistant.AutomationController." + $0.key, $0.value) }))
            let automation = Value.record([
                "id": .int(42), "title": .string("News"), "kind": .string(kind), "everyMinutes": .int(minutes),
                "nextRun": nextRun, "instructions": .string(instructions), "lastResult": .string(lastRun),
            ])
            runtime = LoomRuntime(document: doc, environment: environment, initialState: ["automation": automation, "paused": .bool(paused)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func find(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            func visit(_ element: Element) {
                guard found == nil else { return }
                if element.style.id == id { found = element } else { element.children.forEach(visit) }
            }
            visit(runtime.root)
            return found
        }

        func text(_ id: String) -> [String] {
            guard let element = find(id) else { return [] }
            var result: [String] = []
            func visit(_ element: Element) {
                if element.kind == .text { result.append(element.style.text) }
                element.children.forEach(visit)
            }
            visit(element)
            return result
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }

        func reply(_ name: String, _ args: [Value] = []) throws {
            try XCTUnwrap(calls.replies[name]).send(name, args)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }

        func assertCalls(_ names: [String], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.actions.map(\.name), names, file: file, line: line)
        }
    }

    func testSchedulePausesAndResumesOnlyAfterSuccess() throws {
        let screen = try Screen()
        XCTAssertEqual(screen.text("automation-header"), ["News", "Next run Tomorrow at 9:00 AM"])
        XCTAssertTrue(screen.calls.dates.contains(.int(1_800_000_000)))
        XCTAssertEqual(screen.text("repeats"), ["Repeats", "Every day"])
        XCTAssertEqual(screen.text("next-run"), ["Next Run", "Tomorrow at 9:00 AM"])
        try screen.tap("repeats")
        try screen.tap("next-run")
        screen.assertCalls([])

        try screen.tap("pause")
        try screen.tap("pause")
        try screen.tap("delete")
        screen.assertCalls(["ai.setAutomationPaused"])
        XCTAssertEqual(screen.calls.actions[0].args, [.string("pauseResult"), .int(42), .bool(true)])
        XCTAssertEqual(screen.runtime.value(of: "paused"), .bool(false))
        XCTAssertEqual(screen.runtime.value(of: "pending"), .bool(true))
        try screen.reply("pauseResult", [.string("Assistant offline"), .bool(true)])
        screen.assertCalls(["ai.setAutomationPaused", "ui.info"])
        XCTAssertEqual(screen.calls.actions.last?.args, [.string("Assistant offline")])
        XCTAssertEqual(screen.runtime.value(of: "revision"), .int(0))
        XCTAssertEqual(screen.text("pause"), ["Pause"])

        try screen.tap("pause")
        try screen.reply("pauseResult", [.string(""), .bool(true)])
        XCTAssertEqual(screen.text("automation-header"), ["News", "Paused"])
        XCTAssertEqual(screen.text("pause"), ["Resume"])
        XCTAssertNil(screen.find("next-run"))
        XCTAssertEqual(screen.runtime.value(of: "revision"), .int(1))

        try screen.tap("pause")
        XCTAssertEqual(screen.calls.actions.last?.args, [.string("pauseResult"), .int(42), .bool(false)])
        try screen.reply("pauseResult", [.string(""), .bool(false)])
        XCTAssertEqual(screen.text("next-run"), ["Next Run", "Tomorrow at 9:00 AM"])
        XCTAssertEqual(screen.runtime.value(of: "paused"), .bool(false))
        XCTAssertEqual(screen.runtime.value(of: "pending"), .bool(false))
        XCTAssertEqual(screen.runtime.value(of: "revision"), .int(2))
    }

    func testWatchConfirmsDeletionAndClosesOnlyAfterSuccess() throws {
        let screen = try Screen(kind: "watch", paused: true, minutes: 15)
        XCTAssertEqual(screen.text("automation-header"), ["Watch News", "Paused"])
        XCTAssertEqual(screen.text("repeats"), ["Repeats", "Every 15 min"])
        XCTAssertNil(screen.find("next-run"))
        XCTAssertTrue(screen.calls.dates.isEmpty)

        try screen.tap("delete")
        screen.assertCalls(["ui.confirm"])
        XCTAssertEqual(screen.calls.actions[0].args, [
            .string("deleteConfirmed"), .string("Delete Automation"), .string("\"Watch News\" will stop running."), .string("Delete"),
        ])
        try screen.reply("deleteConfirmed")
        try screen.reply("deleteConfirmed")
        screen.assertCalls(["ui.confirm", "ai.deleteAutomation"])
        XCTAssertEqual(screen.calls.actions.last?.args, [.string("deleteResult"), .int(42)])

        try screen.reply("deleteResult", [.record(["kind": .string("agent"), "message": .string("Could not delete")])])
        screen.assertCalls(["ui.confirm", "ai.deleteAutomation", "ui.info"])
        XCTAssertEqual(screen.calls.actions.last?.args, [.string("Could not delete")])
        XCTAssertEqual(screen.runtime.value(of: "pending"), .bool(false))

        try screen.tap("delete")
        try screen.reply("deleteConfirmed")
        try screen.reply("deleteResult", [.string("")])
        screen.assertCalls(["ui.confirm", "ai.deleteAutomation", "ui.info", "ui.confirm", "ai.deleteAutomation", "ui.done"])
        XCTAssertEqual(screen.calls.actions.last?.args, [.string("deleted")])
        XCTAssertEqual(screen.runtime.value(of: "revision"), .int(0))
    }

    func testOptionalTextAndLinksAndDone() throws {
        let screen = try Screen(minutes: 0, nextRun: .null, instructions: "[Docs](https://example.com)", lastRun: "Summary")
        XCTAssertEqual(screen.text("automation-header"), ["News", "Once"])
        XCTAssertEqual(screen.text("repeats"), ["Repeats", "Once"])
        XCTAssertNil(screen.find("next-run"))
        XCTAssertEqual(Set(screen.calls.markdown.map(\.text)), ["[Docs](https://example.com)", "Summary"])
        let instructions = try XCTUnwrap(screen.find("instructions"))
        XCTAssertEqual(LoomSpans.plainText(instructions.style.spans), "Docs")
        XCTAssertEqual(screen.text("last-run"), ["Summary"])
        screen.runtime.perform(action: try XCTUnwrap(instructions.style.onLink), on: instructions, arguments: [.string("https://example.com")])
        XCTAssertTrue(screen.runtime.handle("primary"))
        screen.assertCalls(["navigate.link", "ui.done"])
        XCTAssertEqual(screen.calls.actions[0].args, [.string("https://example.com")])
        XCTAssertEqual(screen.calls.actions[1].args, [])

        let empty = try Screen()
        XCTAssertNil(empty.find("instructions"))
        XCTAssertNil(empty.find("last-run"))
    }

    func testRepeatsFormatsLegacyIntervals() throws {
        for (minutes, label) in [(60, "Every hour"), (120, "Every 2 hours"), (2880, "Every 2 days"), (65, "Every 65 min"), (-1, "Once")] {
            let screen = try Screen(minutes: minutes, nextRun: .null)
            XCTAssertEqual(screen.text("repeats"), ["Repeats", label])
            XCTAssertEqual(screen.text("automation-header"), ["News", label])
        }
    }
}
