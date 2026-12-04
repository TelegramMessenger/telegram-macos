import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AgentPickerFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "model mode: the search field filters the catalog (picker.search); Return in it does nothing",
        "the catalog: loading row, models with the selected one checked, Load more models (picker.loadMore), Try again after a failed page or first load (picker.retry) with the error text, No models / No search results",
        "a click on a model selects it (picker.chooseModel); effort mode: the four reasoning levels (picker.chooseEffort), or Reasoning unsupported",
        "Save (the modal button) saves the draft (picker.save): Saving… and disabled while it runs; a failure shows the provider message in red and Save works again",
        "when the active provider changes: Active provider changed, the search and rows go away",
        "the title is Choose model or Reasoning effort by mode",
    ]

    private final class Capabilities {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var state: [String: Value] = [
            "active": .bool(true),
            "ready": .bool(false),
            "query": .string(""),
            "models": .list([]),
            "hasMore": .bool(false),
            "loading": .bool(true),
            "catalogError": .null,
            "selectedModel": .null,
            "selectedEffort": .null,
            "saving": .bool(false),
            "canSave": .bool(false),
            "saveError": .null,
        ]

        func publish(_ changes: [String: Value]) {
            state.merge(changes) { _, new in new }
            update?(.record(state))
        }
    }

    private func makeScreen(_ capabilities: Capabilities, mode: String = "model") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.agentpicker.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("agentPicker.state") { _, _, update in
            capabilities.update = update
            update(.record(capabilities.state))
            return { capabilities.update = nil }
        }
        libraries.implement("agentPicker.singleLine") { args in
            .string(args[0].text.components(separatedBy: .newlines).joined(separator: " "))
        }
        libraries.implementAction("agentPicker.search") { args, _ in capabilities.calls.append("search " + args[0].text) }
        libraries.implementAction("agentPicker.pick") { args, _ in capabilities.calls.append("pick " + args[0].text) }
        libraries.implementAction("agentPicker.page") { args, _ in capabilities.calls.append(args[0].isTruthy ? "retry" : "next") }
        libraries.implementAction("agentPicker.save") { _, _ in capabilities.calls.append("save") }
        libraries.implementAction("ui.done") { _, _ in capabilities.calls.append("close") }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Save"))
        XCTAssertEqual(document.meta["width"], .int(360))
        let runtime = LoomRuntime(document: document, initialState: ["mode": .string(mode)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching predicate: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func visit(_ element: Element) {
            if predicate(element) { result.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime) { $0.style.id == id }.first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private func model(_ id: String, name: String, description: String, reasoning: Bool) -> Value {
        .record(["id": .string(id), "name": .string(name), "description": .string(description), "reasoning": .bool(reasoning), "icon": .string("agentPickerIcon::A")])
    }

    func testSearchAndCatalogPaginationWithBothRetryPaths() throws {
        let capabilities = Capabilities()
        let runtime = try makeScreen(capabilities)
        XCTAssertNotNil(row(runtime, "agent_models_loading"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(capabilities.calls, [])

        runtime.writeBinding(try XCTUnwrap(row(runtime, "agent_model_search")), .string("fast\nmodel"))
        XCTAssertEqual(runtime.value(of: "search"), .string("fast model"))
        capabilities.publish(["ready": .bool(true), "query": .string("fast model"), "loading": .bool(false)])
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.NoSearchResults"))

        capabilities.publish(["catalogError": .string("")])
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.LoadFailed"))
        try tap(runtime, "agent_models_retry")

        capabilities.publish([
            "models": .list([model("full/id:one", name: "", description: "Fast answers", reasoning: true)]),
            "hasMore": .bool(true),
            "catalogError": .null,
        ])
        XCTAssertTrue(texts(runtime).contains("full/id:one"))
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.Reasoning • Fast answers"))
        try tap(runtime, "agent_models_more")
        capabilities.publish(["loading": .bool(true)])
        try tap(runtime, "agent_models_more")
        capabilities.publish(["loading": .bool(false), "catalogError": .string("")])
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.LoadMoreFailed"))
        try tap(runtime, "agent_models_more")
        capabilities.publish(["hasMore": .bool(false), "catalogError": .null])
        XCTAssertNil(row(runtime, "agent_models_more"))
        XCTAssertEqual(capabilities.calls, ["search fast model", "retry", "next", "retry"])
    }

    func testModelDraftSaveFailureAndProviderInvalidation() throws {
        let capabilities = Capabilities()
        capabilities.publish(["models": .list([model("provider/model-v2", name: "Model 2", description: "", reasoning: false)]), "loading": .bool(false)])
        let runtime = try makeScreen(capabilities)
        try tap(runtime, "agent_model_provider/model-v2")
        XCTAssertEqual(capabilities.calls, [])

        capabilities.publish(["ready": .bool(true)])
        try tap(runtime, "agent_model_provider/model-v2")
        capabilities.publish(["selectedModel": .string("provider/model-v2"), "canSave": .bool(true)])
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true)]))
        XCTAssertTrue(runtime.handle("primary"))
        capabilities.publish(["saving": .bool(true), "canSave": .bool(false)])
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Agent.PickerController.Saving"), "enabled": .bool(false)]))
        XCTAssertTrue(runtime.handle("primary"))
        capabilities.publish(["saving": .bool(false), "canSave": .bool(true), "saveError": .string("Agent.PickerController.ProviderNoResponse")])
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.ProviderNoResponse"))
        XCTAssertTrue(runtime.handle("primary"))
        capabilities.publish(["active": .bool(false), "canSave": .bool(false), "saveError": .null])
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.ActiveProviderChanged"))
        XCTAssertNil(row(runtime, "agent_model_search"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertEqual(runtime.value(of: "picker"), .record(capabilities.state))
        XCTAssertEqual(capabilities.calls, ["pick provider/model-v2", "save", "save"])
    }

    func testReasoningEffortUpdatesDraftAndKeepsThePickerOpenAfterSave() throws {
        let capabilities = Capabilities()
        capabilities.publish(["ready": .bool(true), "loading": .bool(false), "selectedEffort": .string("medium")])
        let runtime = try makeScreen(capabilities, mode: "effort")
        XCTAssertNil(row(runtime, "agent_model_search"))
        XCTAssertNotNil(row(runtime, "agent_effort_fast"))
        XCTAssertNotNil(row(runtime, "agent_effort_medium"))
        XCTAssertNotNil(row(runtime, "agent_effort_expert"))
        XCTAssertNotNil(row(runtime, "agent_effort_ultra"))
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "agent_effort_expert")
        capabilities.publish(["selectedEffort": .string("expert"), "canSave": .bool(true)])
        XCTAssertTrue(runtime.handle("primary"))
        capabilities.publish(["canSave": .bool(false)])
        XCTAssertNotNil(row(runtime, "agent_effort_expert"))
        XCTAssertEqual(runtime.value(of: "picker"), .record(capabilities.state))
        XCTAssertEqual(capabilities.calls, ["pick expert", "save"])

        capabilities.publish(["selectedEffort": .null])
        XCTAssertNil(row(runtime, "agent_effort_expert"))
        XCTAssertTrue(texts(runtime).contains("Agent.PickerController.ReasoningUnsupported"))
    }
}
