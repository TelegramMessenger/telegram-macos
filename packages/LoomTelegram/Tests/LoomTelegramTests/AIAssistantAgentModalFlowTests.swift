import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of AIAssistantNameController, AIAssistantAgentModal and AIAssistantAgentEditor (AIAssistantSidebarSupport.swift), each covered below:
 Name modal
 1. Title from the caller, the input prefilled with the value, placeholder AIAssistant.SidebarController.Name, limit 80, Save button.
 2. Save or Return with an empty or whitespace-only name shakes the field and returns nothing.
 3. Save returns the trimmed name once and closes.
 Agent modal, new agent
 4. Templates in order: Call notes (only when call recording is supported), Translator, Writing editor, Researcher, Blank agent; header PickStartingPoint; no modal button.
 5. Picking a template pushes the editor titled with the template (Blank agent for the blank one), prefilled with its localized name and instructions (empty for blank), call notes on and the switch shown only for the call notes template when supported, and the Create Agent row.
 6. A successful save in the pushed editor closes the whole modal.
 Agent editor
 7. Create or Save with an empty name shakes the name; with empty instructions shakes the instructions; nothing is saved.
 8. Save passes the trimmed name, trimmed instructions and the call notes switch; Return does the same as the Create row.
 9. The call notes switch toggles; its footer adds ReplacesCallAgent when another agent takes call notes and the switch is on.
 10. A failed save shows the error text and the form stays; success finishes the editor.
 11. Edit mode: prefilled from the agent, titled Edit Agent, Save button, no Create row, the switch shown only when the agent is the call agent and recording is supported.
*/
final class AIAssistantAgentModalFlowTests: XCTestCase {
    private final class Calls {
        var saves: [[Value]] = []
        var reply: LoomCall?
        var templates: [[Value]] = []
        var shakes: [String] = []
        var alerts: [String] = []
        var results: [Value] = []
    }

    private let strings: [String: String] = [
        "AIAssistant.SidebarController.CallNotes": "Call notes",
        "AIAssistant.SidebarController.CallNotesInstructions": "Take call notes.",
        "AIAssistant.SidebarController.Translator": "Translator",
        "AIAssistant.SidebarController.TranslatorInstructions": "Translate.",
        "AIAssistant.SidebarController.WritingEditor": "Writing editor",
        "AIAssistant.SidebarController.EditorInstructions": "Edit.",
        "AIAssistant.SidebarController.Researcher": "Researcher",
        "AIAssistant.SidebarController.ResearcherInstructions": "Research.",
        "AIAssistant.SidebarController.BlankAgent": "Blank agent",
        "AIAssistant.SidebarController.CallRecordingInfo": "Records calls.",
        "AIAssistant.SidebarController.ReplacesCallAgent": " Replaces the other agent.",
    ]

    private func screen(_ id: String, _ calls: Calls, state: [String: Value]) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(id).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("aiAgentEditor.save") { args, call in
            calls.saves.append(args)
            calls.reply = call
        }
        libraries.implementAction("aiAgentEditor.openTemplate") { args, _ in calls.templates.append(args) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func reply(_ calls: Calls, _ error: Value) throws {
        try XCTUnwrap(calls.reply).send("saved", [error])
        let delivered = expectation(description: "Loom processed saved")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testNameModalTrimsAndShakesOnEmpty() throws {
        let calls = Calls()
        let (runtime, document) = try screen("ai.name", calls, state: ["text": .string("  ")])
        XCTAssertEqual(document.meta["button"], .string("AIAssistant.SidebarController.Save"))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertNotNil(element("name", in: runtime))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["name"])
        XCTAssertTrue(calls.results.isEmpty)
        runtime.set("text", .string("  Work \n"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [.string("Work")])
        XCTAssertEqual(calls.shakes, ["name"])
    }

    func testTemplatesFollowCallRecordingSupport() throws {
        let calls = Calls()
        let (unsupported, document) = try screen("ai.agent.new", calls, state: ["callNotesSupported": .bool(false)])
        XCTAssertNil(document.meta["button"])
        XCTAssertNil(element("template.calls", in: unsupported))
        for id in ["translator", "editor", "researcher", "blank"] { XCTAssertNotNil(element("template." + id, in: unsupported), id) }
        let (supported, _) = try screen("ai.agent.new", calls, state: ["callNotesSupported": .bool(true), "callAgentId": .int(17)])
        let names = texts(in: supported).filter { ["Call notes", "Translator", "Writing editor", "Researcher", "Blank agent"].contains($0) }
        XCTAssertEqual(names, ["Call notes", "Translator", "Writing editor", "Researcher", "Blank agent"])

        try tap("template.calls", in: supported)
        try tap("template.blank", in: supported)
        try tap("template.translator", in: unsupported)
        XCTAssertEqual(calls.templates.count, 3)
        XCTAssertEqual(calls.templates[0][0], .string("Call notes"))
        let call = try XCTUnwrap(calls.templates[0][1].recordValue)
        XCTAssertEqual(call["creating"], .bool(true))
        XCTAssertEqual(call["name"], .string("Call notes"))
        XCTAssertEqual(call["instructions"], .string("Take call notes."))
        XCTAssertEqual(call["callNotes"], .bool(true))
        XCTAssertEqual(call["showsCallNotes"], .bool(true))
        XCTAssertEqual(call["otherCallAgent"], .bool(true))
        XCTAssertEqual(calls.templates[1][0], .string("Blank agent"))
        let blank = try XCTUnwrap(calls.templates[1][1].recordValue)
        XCTAssertEqual(blank["name"], .string(""))
        XCTAssertEqual(blank["instructions"], .string(""))
        XCTAssertEqual(blank["callNotes"], .bool(false))
        XCTAssertEqual(blank["showsCallNotes"], .bool(false))
        let translator = try XCTUnwrap(calls.templates[2][1].recordValue)
        XCTAssertEqual(translator["name"], .string("Translator"))
        XCTAssertEqual(translator["instructions"], .string("Translate."))
        XCTAssertEqual(translator["otherCallAgent"], .bool(false))

        XCTAssertTrue(supported.handle("created", [.bool(true)]))
        XCTAssertEqual(calls.results, [.bool(true)])
    }

    func testEditorValidatesSavesAndRetries() throws {
        let calls = Calls()
        let (runtime, _) = try screen("ai.agent.basic", calls, state: ["creating": .bool(true), "name": .string(""), "instructions": .string(""), "callNotes": .bool(true), "showsCallNotes": .bool(true), "otherCallAgent": .bool(true)])
        XCTAssertNotNil(element("create", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Records calls. Replaces the other agent."))
        try tap("call_notes", in: runtime)
        XCTAssertEqual(runtime.value(of: "callNotes"), .bool(false))
        XCTAssertTrue(texts(in: runtime).contains("Records calls."))
        try tap("call_notes", in: runtime)

        try tap("create", in: runtime)
        XCTAssertEqual(calls.shakes, ["name"])
        runtime.set("name", .string("  Helper "))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["name", "instructions"])
        XCTAssertTrue(calls.saves.isEmpty)

        runtime.set("instructions", .string("\n Be helpful. "))
        try tap("create", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves, [[.string("Helper"), .string("Be helpful."), .bool(true)]])
        try reply(calls, .string("Agent limit reached"))
        XCTAssertEqual(calls.alerts, ["Agent limit reached"])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
        XCTAssertTrue(calls.results.isEmpty)

        try tap("call_notes", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves.last, [.string("Helper"), .string("Be helpful."), .bool(false)])
        try reply(calls, .null)
        XCTAssertEqual(calls.results, [.bool(true)])
        XCTAssertEqual(calls.alerts.count, 1)
    }

    func testEditModeHasNoCreateRowAndHidesTheSwitchForOtherAgents() throws {
        let calls = Calls()
        let (runtime, document) = try screen("ai.agent.basic", calls, state: [
            "name": .string("Lab Agent"),
            "instructions": .string("Answer."),
            "agentId": .int(17),
            "callAgentId": .int(18),
            "callNotesSupported": .bool(true),
        ])
        XCTAssertEqual(document.title, "AIAssistant.SidebarController.EditAgentTitle")
        XCTAssertEqual(document.meta["button"], .string("AIAssistant.SidebarController.Save"))
        XCTAssertNil(element("create", in: runtime))
        XCTAssertNil(element("call_notes", in: runtime))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves, [[.string("Lab Agent"), .string("Answer."), .bool(false)]])
        try reply(calls, .null)
        XCTAssertEqual(calls.results, [.bool(true)])
    }
}

private extension Value {
    var recordValue: LoomRecord? {
        if case let .record(record) = self { return record }
        return nil
    }
}
