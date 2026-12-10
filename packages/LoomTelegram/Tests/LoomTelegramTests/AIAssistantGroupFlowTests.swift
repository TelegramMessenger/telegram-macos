import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AIAssistantGroupFlowTests: XCTestCase {
    private final class Calls {
        var revisions: [Value] = []
        var cancellations: [Value] = []
        var update: ((Value) -> Void)?
        var actions: [[Value]] = []

        func publish(_ ids: [Int], error: String? = nil) {
            update?(.record([
                "revision": revisions.last ?? .null,
                "items": error == nil ? .list(ids.map { .record(["id": .int($0), "name": .string("Agent \($0)")]) }) : .null,
                "error": error.map { .record(["kind": .string("agent"), "message": .string($0)]) } ?? .null,
            ]))
        }
    }

    private func screen(_ calls: Calls, maximum: Int = 8) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.group.create.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("ai.groupAgents") { args, _, update in
            calls.revisions.append(args[0])
            calls.update = update
            return { calls.cancellations.append(args[0]) }
        }
        for action in ["ai.openAgentCreator", "ai.createGroup", "ui.shake", "ui.info", "ui.done"] {
            libraries.implementAction(action) { args, _ in calls.actions.append([.string(action)] + args) }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: source, prelude: prelude, libraries: libraries).binary))
        XCTAssertEqual(document.title, "AIAssistant.GroupController.NewGroup")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("AIAssistant.GroupController.Create"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["width"], .int(380))
        let runtime = LoomRuntime(document: document, initialState: ["maximum": .int(maximum)], libraries: libraries, trust: .app)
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
        elements(runtime, matching: { $0.style.id == id }).first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func hasText(_ runtime: LoomRuntime, _ text: String) -> Bool {
        !elements(runtime, matching: { $0.kind == .text && $0.style.text == text }).isEmpty
    }

    func testValidationThenCreateFailureAndRetry() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish([1, 2])
        runtime.set("name", .string("   \n"))
        XCTAssertTrue(runtime.handle("primary"))
        runtime.set("name", .string(String(repeating: "🦊", count: 31)))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        runtime.set("name", .string("  Trip planners\n"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, [
            [.string("ui.shake"), .string("name")],
            [.string("ui.shake"), .string("name")],
            [.string("ui.info"), .string("AIAssistant.GroupController.AgentRequired")],
        ])

        try tap(runtime, "member.2")
        try tap(runtime, "member.1")
        let create: [Value] = [.string("ai.createGroup"), .string("groupCreated"), .string("Trip planners"), .list([.int(2), .int(1)])]
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        try tap(runtime, "newAgent")
        XCTAssertEqual(Array(calls.actions.dropFirst(3)), [create])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(true))
        XCTAssertTrue(runtime.handle("groupCreated", [.string("Service unavailable")]))
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        XCTAssertTrue(runtime.handle("groupCreated", [.null]))
        XCTAssertEqual(Array(calls.actions.dropFirst(3)), [create, [.string("ui.info"), .string("Service unavailable")], create, [.string("ui.done")]])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(2), .int(1)]))
    }

    func testSelectionOrderLimitAndLeadPromotion() throws {
        let calls = Calls()
        let runtime = try screen(calls, maximum: 2)
        calls.publish([1, 2, 3])
        try tap(runtime, "member.2")
        try tap(runtime, "member.1")
        try tap(runtime, "member.3")
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(2), .int(1)]))
        XCTAssertEqual(row(runtime, "member.2")?.style.minHeight, 48)
        XCTAssertEqual(row(runtime, "member.1")?.style.minHeight, 40)
        XCTAssertTrue(hasText(runtime, "AIAssistant.GroupController.Lead"))
        try tap(runtime, "member.2")
        try tap(runtime, "member.3")
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(1), .int(3)]))
        XCTAssertEqual(row(runtime, "member.1")?.style.minHeight, 48)
        XCTAssertEqual(row(runtime, "member.2")?.style.minHeight, 40)
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testNewAgentReloadsAndOnlyJoinsWhenThereIsRoom() throws {
        let calls = Calls()
        let runtime = try screen(calls, maximum: 2)
        XCTAssertEqual(calls.revisions, [.int(0)])
        XCTAssertNil(row(runtime, "newAgent"))
        XCTAssertTrue(hasText(runtime, "AIAssistant.GroupController.LoadingAgents"))
        calls.publish([])
        XCTAssertTrue(hasText(runtime, "AIAssistant.GroupController.FirstAgentInfo"))
        try tap(runtime, "newAgent")
        XCTAssertEqual(calls.actions, [[.string("ai.openAgentCreator"), .string("agentCreated")]])
        XCTAssertTrue(runtime.handle("agentCreated", [.int(1)]))
        _ = runtime.flush()
        calls.publish([1])
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(1)]))
        XCTAssertEqual(row(runtime, "member.1")?.style.minHeight, 48)
        try tap(runtime, "newAgent")
        XCTAssertTrue(runtime.handle("agentCreated", [.int(2)]))
        _ = runtime.flush()
        try tap(runtime, "newAgent")
        XCTAssertTrue(runtime.handle("agentCreated", [.int(3)]))
        _ = runtime.flush()
        calls.publish([1, 2, 3])
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(1), .int(2)]))
        XCTAssertNotNil(row(runtime, "member.3"))
        XCTAssertEqual(calls.revisions, [.int(0), .int(1), .int(2), .int(3)])
        XCTAssertEqual(calls.cancellations, [.int(0), .int(1), .int(2)])
    }

    func testLoadErrorsKeepTheLastListAndRefreshDropsMissingMembers() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish([], error: "Couldn't load agents [retry](url)")
        XCTAssertTrue(hasText(runtime, "Couldn't load agents [retry](url)"))
        try tap(runtime, "newAgent")
        XCTAssertTrue(runtime.handle("agentCreated", [.int(1)]))
        _ = runtime.flush()
        calls.publish([1, 2])
        try tap(runtime, "member.2")
        try tap(runtime, "newAgent")
        XCTAssertTrue(runtime.handle("agentCreated", [.int(3)]))
        _ = runtime.flush()
        calls.publish([], error: "Couldn't refresh agents")
        XCTAssertTrue(hasText(runtime, "Couldn't refresh agents"))
        XCTAssertNotNil(row(runtime, "member.1"))
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(1), .int(2)]))
        try tap(runtime, "newAgent")
        XCTAssertTrue(runtime.handle("agentCreated", [.int(4)]))
        _ = runtime.flush()
        calls.publish([2, 3, 4])
        XCTAssertNil(row(runtime, "member.1"))
        XCTAssertEqual(row(runtime, "member.2")?.style.minHeight, 48)
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(2), .int(4)]))
        XCTAssertTrue(runtime.handle("toggleMember", [.int(1)]))
        XCTAssertEqual(runtime.value(of: "members"), .list([.int(2), .int(4)]))
        XCTAssertEqual(runtime.value(of: "loadError"), .null)
    }

    func testClosingDuringCreateIgnoresTheLateReply() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish([1])
        try tap(runtime, "member.1")
        runtime.set("name", .string("Trip planners"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("groupCreated", [.string("Late error")]))
        XCTAssertEqual(calls.actions.map { $0[0] }, [.string("ai.createGroup"), .string("ui.done")])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
    }

    func testLegacyEntriesOrderIconsL10nKeysAndCounterAcrossVariants() throws {
        func ids(_ runtime: LoomRuntime) -> [String] {
            elements(runtime, matching: { !$0.style.id.isEmpty }).map(\.style.id)
        }
        func texts(_ runtime: LoomRuntime) -> [String] {
            elements(runtime, matching: { $0.kind == .text }).map(\.style.text)
        }

        let calls = Calls()
        let runtime = try screen(calls, maximum: 8)
        XCTAssertEqual(ids(runtime), ["name"])
        XCTAssertEqual(texts(runtime), [
            "AIAssistant.GroupController.Name",
            "AIAssistant.GroupController.Members",
            "AIAssistant.GroupController.LoadingAgents",
        ])
        let nameField = try XCTUnwrap(row(runtime, "name"))
        XCTAssertEqual(nameField.kind, .textField)
        XCTAssertEqual(nameField.style.placeholder, "AIAssistant.GroupController.NamePlaceholder")
        XCTAssertFalse(nameField.style.secure)

        calls.publish([])
        XCTAssertEqual(ids(runtime), ["name", "newAgent"])
        XCTAssertEqual(texts(runtime), [
            "AIAssistant.GroupController.Name",
            "AIAssistant.GroupController.Members",
            "AIAssistant.GroupController.NewAgent",
            "AIAssistant.GroupController.FirstAgentInfo",
        ])
        XCTAssertEqual(elements(runtime, matching: { $0.kind == .image }).map(\.style.image), ["icon.peerInfoAddMember"])

        calls.publish([1, 2, 3])
        try tap(runtime, "member.2")
        try tap(runtime, "member.1")
        XCTAssertEqual(ids(runtime), ["name", "member.1", "member.2", "member.3", "newAgent"])
        XCTAssertEqual(texts(runtime), [
            "AIAssistant.GroupController.Name",
            "AIAssistant.GroupController.Members",
            "Agent 1",
            "Agent 2",
            "AIAssistant.GroupController.Lead",
            "Agent 3",
            "AIAssistant.GroupController.NewAgent",
            "AIAssistant.GroupController.GroupMembersLimit_other",
        ])
        let checkboxes = elements(runtime, matching: { $0.kind == .image && !$0.style.checkmark.isEmpty })
        XCTAssertEqual(checkboxes.map(\.style.accessibilityRole), ["checkBox", "checkBox", "checkBox"])
        XCTAssertEqual(checkboxes.map { $0.style.value != 0 }, [true, true, false])
        XCTAssertEqual(elements(runtime, matching: { $0.kind == .image && $0.style.checkmark.isEmpty }).map(\.style.image), ["icon.peerInfoAddMember"])
        XCTAssertEqual(elements(runtime, matching: { $0.kind == .text && $0.style.text == "AIAssistant.GroupController.NewAgent" }).first?.style.foreground, .token("accent"))

        runtime.set("name", .string(String(repeating: "a", count: 47)))
        XCTAssertEqual(texts(runtime), [
            "AIAssistant.GroupController.Name",
            "13",
            "AIAssistant.GroupController.Members",
            "Agent 1",
            "Agent 2",
            "AIAssistant.GroupController.Lead",
            "Agent 3",
            "AIAssistant.GroupController.NewAgent",
            "AIAssistant.GroupController.GroupMembersLimit_other",
        ])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(row(runtime, "newAgent")?.style.disabled, true)
    }
}
