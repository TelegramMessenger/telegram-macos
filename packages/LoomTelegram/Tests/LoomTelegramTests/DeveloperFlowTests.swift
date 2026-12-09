import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class DeveloperFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.developer.loom"), encoding: .utf8)
    }

    private static let switches = ["logs", "nativeGraphicContext", "showPeerId", "fastButtonsMode", "newsSkipReadHistory", "animateInputEmoji", "network", "downloads", "debugWebApp", "remoteVideo", "remoteAudio", "compactMemory", "accessibilityTree"]

    func testEveryRowCallsTheDeveloperLibrary() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        var settings: [String: Value] = ["ready": .bool(true), "logs": .bool(false), "animateInputEmoji": .bool(false), "nativeGraphicContext": .bool(false), "remoteVideo": .bool(true), "remoteAudio": .bool(true), "compactMemory": .bool(true), "debugWebApp": .bool(false), "network": .bool(false), "engine": .string("mtProtoKit"), "activeEngine": .string("mtProtoKit"), "downloads": .bool(false), "showPeerId": .bool(false), "fastButtonsMode": .bool(false), "newsSkipReadHistory": .bool(false), "accessibilityTree": .bool(true), "newsFeed": .bool(true), "debug": .bool(true)]
        var push: ((Value) -> Void)?
        var calls: [String] = []
        var menus: [[String]] = []
        libraries.implementSource("developer.settings") { _, _, update in
            push = update
            update(.record(settings))
            return {}
        }
        libraries.implementAction("developer.set") { args, _ in
            calls.append("set \(args[0].text) \(args[1].isTruthy)")
            settings[args[0].text] = .bool(args[1].isTruthy)
            push?(.record(settings))
        }
        libraries.implementAction("developer.setEngine") { args, _ in
            calls.append("engine \(args[0].text)")
            settings["engine"] = args[0]
            push?(.record(settings))
        }
        for name in ["addAccount", "openLogs", "memoryReport", "accessibilityAudit", "crash"] {
            libraries.implementAction("developer.\(name)") { _, _ in calls.append(name) }
        }
        libraries.implementAction("developer.reset") { args, _ in calls.append("reset \(args[0].text)") }
        libraries.implementAction("ui.menu") { args, call in
            menus.append((args[1].asList ?? []).map { $0.asRecord?["id"]?.text ?? "" })
            call.send(args[0].text, [.string("rust")])
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "developer functions need app trust")
        XCTAssertEqual(doc.meta["ready"]?.asString, "settings")

        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func element(_ id: String) -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }
        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }
        XCTAssertNil(element("legacyMenu"))
        for id in DeveloperFlowTests.switches {
            try tap(id)
        }
        XCTAssertEqual(calls, DeveloperFlowTests.switches.map { "set \($0) \(!$0.isOnInitially)" })
        calls = []
        for id in ["addAccount", "openLogs", "memoryReport", "accessibilityAudit", "crash", "clearDatabase", "clearDatabaseAndCache"] {
            try tap(id)
        }
        XCTAssertEqual(calls, ["addAccount", "openLogs", "memoryReport", "accessibilityAudit", "crash", "reset database", "reset databaseAndCache"])

        calls = []
        try tap("engine")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(menus, [["mtProtoKit", "rust"]])
        XCTAssertEqual(calls, ["engine rust"])
        XCTAssertTrue(runtime.handle("menu", [.string("logs")]))
        XCTAssertEqual(menus.count, 1, "only the engine row has a menu")

        settings["newsFeed"] = .bool(false)
        settings["debug"] = .bool(false)
        push?(.record(settings))
        _ = runtime.flush()
        XCTAssertNil(element("newsSkipReadHistory"))
        XCTAssertNil(element("remoteVideo"))
        XCTAssertNil(element("remoteAudio"))
        XCTAssertNotNil(element("compactMemory"))
    }

    func testNothingRendersBeforeTheSettingsLoad() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("developer.settings") { _, _, _ in {} }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var ids: [String] = []
        func visit(_ e: Element) { if !e.style.id.isEmpty { ids.append(e.style.id) }; e.children.forEach(visit) }
        visit(runtime.root)
        XCTAssertEqual(ids, [])
    }
}

private extension Value {
    var asRecord: [String: Value]? {
        if case let .record(r) = self { return r.dictionary }
        return nil
    }
}

private extension String {
    var isOnInitially: Bool { ["remoteVideo", "remoteAudio", "compactMemory", "accessibilityTree"].contains(self) }
}
