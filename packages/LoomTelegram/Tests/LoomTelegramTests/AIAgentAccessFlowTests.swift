import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AIAgentAccessFlowTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func texts(_ runtime: LoomRuntime, _ id: String) -> [String] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private func access(_ id: Int, _ key: String, _ name: String, _ level: String, _ folderCount: Int) -> Value {
        .record(["id": .int(id), "key": .string(key), "name": .string(name), "level": .string(level), "folderCount": .int(folderCount)])
    }

    func testListSummarisesAccessAndOpensTheAgentScreen() throws {
        let libraries = LoomTelegramLibraries.registry()
        var opened: [String] = []
        libraries.implementSource("aiAccess.list") { _, _, update in
            update(.record([
                "general": .record(["key": .string("general"), "level": .string("full"), "folders": .list([])]),
                "agents": .list([self.access(1, "agent-1", "Inbox Triage", "ask", 2), self.access(2, "agent-2", "Weekly Digest", "readOnly", 0)]),
            ]))
            return {}
        }
        libraries.implementAction("aiAccess.open") { args, _ in opened.append("\(args[0].text) \(args[1].text)") }
        let doc = try Document(data: LoomCompiler.compile(try source("ai.access"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "AIAssistant.SafetyController.AgentAccess")
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertEqual(texts(runtime, "general").last, "AIAssistant.SafetyController.AllChats")
        XCTAssertEqual(texts(runtime, "agent.1"), ["Inbox Triage", "AIAssistant.SafetyController.AskBeforeEveryChange · AIAssistant.SafetyController.Folders_other"])
        XCTAssertEqual(texts(runtime, "agent.2").last, "AIAssistant.SafetyController.ReadOnly · AIAssistant.SafetyController.AllChats")
        try tap(runtime, "general")
        try tap(runtime, "agent.1")
        XCTAssertEqual(opened, ["general AIAssistant.SafetyController.GeneralAssistant", "agent-1 Inbox Triage"])
    }

    func testAgentScreenChangesLevelAndFoldersThroughTheLibrary() throws {
        let libraries = LoomTelegramLibraries.registry()
        var level = "ask"
        var chosen: [Int] = [2]
        var pushAccess: ((Value) -> Void)?
        var pushFolders: ((Value) -> Void)?
        var calls: [String] = []
        let all: [(Int, String)] = [(1, "Work"), (2, "Family"), (3, "News")]
        func accessValue() -> Value { .record(["level": .string(level), "folders": .list(chosen.map(Value.int))]) }
        func foldersValue() -> Value {
            .record([
                "items": .list(all.map { .record(["id": .int($0.0), "title": .string($0.1), "emoticon": .null]) }),
                "selected": .list(chosen.map(Value.int)),
            ])
        }
        libraries.implementSource("aiAccess.get") { args, _, update in
            XCTAssertEqual(args.first?.text, "agent-7")
            pushAccess = update
            update(accessValue())
            return {}
        }
        libraries.implementSource("aiAccess.folders") { args, _, update in
            XCTAssertEqual(args.first?.text, "agent-7")
            pushFolders = update
            update(foldersValue())
            return {}
        }
        libraries.implementAction("aiAccess.setLevel") { args, _ in
            calls.append("level \(args[1].text)")
            level = args[1].text
            pushAccess?(accessValue())
        }
        libraries.implementAction("aiAccess.setFolders") { args, _ in
            let ids: [Int] = (args[1].asList ?? []).compactMap { if case let .record(r) = $0, case let .int(id)? = r["folderId"] { return id }; return nil }
            calls.append("folders \(ids)")
            chosen = ids
            pushAccess?(accessValue())
            pushFolders?(foldersValue())
        }
        let doc = try Document(data: LoomCompiler.compile(try source("ai.access.agent"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["key": .string("agent-7")], libraries: libraries, trust: .app)
        runtime.activateSources()
        func checked() -> [String] {
            elements(runtime, { $0.style.id != "" && $0.style.onTap != nil }).filter { row in
                var on = false
                func visit(_ e: Element) { if e.kind == .image && e.style.image == "check" && !e.style.hidden { on = true }; e.children.forEach(visit) }
                visit(row)
                return on
            }.map { $0.style.id }
        }
        XCTAssertEqual(checked(), ["level.ask", "folder.2"])
        try tap(runtime, "level.readOnly")
        try tap(runtime, "folder.3")
        XCTAssertEqual(checked(), ["level.readOnly", "folder.2", "folder.3"])
        try tap(runtime, "folder.2")
        XCTAssertEqual(checked(), ["level.readOnly", "folder.3"])
        try tap(runtime, "all")
        XCTAssertEqual(checked(), ["level.readOnly", "all"])
        XCTAssertEqual(calls, ["level readOnly", "folders [2, 3]", "folders [3]", "folders []"])
    }
}
