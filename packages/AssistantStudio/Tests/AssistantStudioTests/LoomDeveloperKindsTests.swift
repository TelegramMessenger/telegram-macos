import Foundation
import LoomCompiler
import LoomCore
import LoomTools
#if canImport(LoomToolsGallery)
import LoomToolsGallery
#endif
import LoomUI
import XCTest
@testable import AssistantStudio

final class LoomDeveloperKindsTests: XCTestCase {
    private var root: URL!
    private var resolver: LoomScreenResolver!
    private var host: LoomDeveloperResolverScreens!
    private var runner: LoomDeveloperScreenRunner!
    private let bundledSource = "state count = 0\nVStack { Text(\"Bundled\").id(\"title\") }"

    override func setUpWithError() throws {
        StudioLabEnvironment.installFixtureMetadata()
        try super.setUpWithError()
        LoomCompilation.useInProcessCompiler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-developer-kinds-" + UUID().uuidString, isDirectory: true)
        let screens = root.appendingPathComponent("Sources/DemoUI/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        for id in ["demo.counter", "locked.screen"] {
            try bundledSource.write(to: screens.appendingPathComponent(id + ".loom"), atomically: true, encoding: .utf8)
        }
        var resolver = LoomScreenResolver(directory: root.appendingPathComponent("overrides", isDirectory: true), prelude: nil)
        resolver.overrideTrust = .user
        self.resolver = resolver
        LoomScreenResolver.lockedScreen = { $0 == "locked.screen" }
        host = LoomDeveloperResolverScreens(resolver: { [unowned self] in self.resolver }, bundled: {
            ["demo.counter": screens.appendingPathComponent("demo.counter.loom"), "locked.screen": screens.appendingPathComponent("locked.screen.loom")]
        })
        runner = LoomDeveloperScreenRunner(host: host, drafts: root.appendingPathComponent("drafts", isDirectory: true))
    }

    override func tearDownWithError() throws {
        LoomScreenResolver.lockedScreen = nil
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func liveTitle(_ id: String) throws -> String? {
        let (document, _) = resolver.resolve(id: id, bundled: try resolver.compile(bundledSource))
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(), libraries: .standard, trust: .user)
        _ = runtime.flush()
        var title: String?
        runtime.root.forEachDescendant { if $0.style.id == "title" { title = $0.style.text } }
        return title
    }

    func testAScreenWithModulesNextToItChecksCleanAndItsOverrideCarriesThem() throws {
        let screens = root.appendingPathComponent("Sources/PartsUI/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        let part = "component PartTitle(text) { Text(text).id(\"title\") }"
        let screen = "import \"./parts.row.loom\"\nstate count = 0\nVStack { PartTitle(text: \"Bundled\") }"
        try part.write(to: screens.appendingPathComponent("parts.row.loom"), atomically: true, encoding: .utf8)
        try screen.write(to: screens.appendingPathComponent("parts.screen.loom"), atomically: true, encoding: .utf8)
        let parts = LoomDeveloperResolverScreens(resolver: { [unowned self] in self.resolver }, bundled: { ["parts.screen": screens.appendingPathComponent("parts.screen.loom")] })
        XCTAssertEqual(parts.check(id: "parts.screen", source: screen), [])
        let edited = screen.replacingOccurrences(of: "\"Bundled\"", with: "\"Edited\"")
        try parts.apply(id: "parts.screen", source: edited)
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(resolver.directory).appendingPathComponent("parts.row.loom"), encoding: .utf8), part)
        XCTAssertFalse(try resolver.compileOverride(id: "parts.screen", data: Data(edited.utf8)).state.isEmpty)
        XCTAssertEqual(parts.check(id: "parts.screen", source: edited), [])
    }

    func testKindsListingLocksAndContractFailure() throws {
        XCTAssertEqual(LoomDeveloperKind.of("/Users/me/Projects/clock"), .addon)
        XCTAssertEqual(LoomDeveloperKind.of(LoomDeveloperScreenRunner.key("chat.list")), .screen)
        XCTAssertEqual(LoomDeveloperKind.of(LoomDeveloperKind.demo.key("layout")), .demo)
        XCTAssertEqual(LoomDeveloperKind.id(LoomDeveloperScreenRunner.key("chat.list")), "chat.list")
        let screens = host.screens()
        XCTAssertEqual(screens.map(\.id), ["demo.counter", "locked.screen"])
        XCTAssertEqual(screens.first?.group, "DemoUI")
        XCTAssertNil(screens.first?.refusal)
        XCTAssertNotNil(screens.last?.refusal)

        let locked = LoomDeveloperScreenRunner.key("locked.screen")
        XCTAssertThrowsError(try runner.save(locked, text: bundledSource + "\n"))
        runner.run(locked)
        XCTAssertEqual(runner.phase, .failed)
        XCTAssertNil(resolver.overrideURL(id: "locked.screen"))
        XCTAssertThrowsError(try runner.revert(locked))

        let key = LoomDeveloperScreenRunner.key("demo.counter")
        try runner.save(key, text: "VStack { Text(\"No state\").id(\"title\") }")
        runner.run(key)
        XCTAssertEqual(runner.phase, .failed)
        XCTAssertFalse(runner.diagnostics.isEmpty)
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
    }

    func testHandEditAssistantDraftDiscardAndRevertLifecycle() throws {
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        let edited = bundledSource.replacingOccurrences(of: "Bundled", with: "Edited")
        try runner.save(key, text: edited)
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
        runner.run(key)
        XCTAssertEqual(runner.phase, .running)
        XCTAssertEqual(try liveTitle("demo.counter"), "Edited")
        XCTAssertEqual(runner.history(key).count, 1)

        try runner.save(key, text: edited.replacingOccurrences(of: "Edited", with: "Live"))
        XCTAssertEqual(try liveTitle("demo.counter"), "Live")

        try runner.save(key, text: bundledSource.replacingOccurrences(of: "Bundled", with: "Assistant"), byAssistant: true)
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Live")
        XCTAssertTrue(runner.assistantContext(key, file: "demo.counter.loom", dirty: false)?.contains("Change not applied yet") == true)
        try runner.save(key, text: edited.replacingOccurrences(of: "Edited", with: "Live"), byAssistant: true)
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(runner.assistantContext(key, file: "demo.counter.loom", dirty: false)?.contains("Change not applied yet"), false)
        runner.discardDraft(key)
        XCTAssertEqual(try liveTitle("demo.counter"), "Live")

        try runner.save(key, text: bundledSource.replacingOccurrences(of: "Bundled", with: "Assistant"), byAssistant: true)
        runner.run(key)
        XCTAssertEqual(try liveTitle("demo.counter"), "Assistant")
        try runner.revert(key)
        XCTAssertEqual(runner.phase, .stopped)
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
    }

    func testDemoDuplicationScreenHistoryAndPreviewPane() throws {
        let demos = root.appendingPathComponent("demos", isDirectory: true)
        let current = demos.appendingPathComponent("current/engine", isDirectory: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        let source = "import parts from \"./parts.loom\"\nScreen { Header(text: \"Stacks\") }\n"
        try source.write(to: current.appendingPathComponent("stacks.loom"), atomically: true, encoding: .utf8)
        try "func helper() = 1\n".write(to: current.appendingPathComponent("parts.loom"), atomically: true, encoding: .utf8)
        try #"{"format": 1, "pages": [{"id": "stacks", "section": "Layout", "title": "Stacks", "summary": "Stacks", "path": "engine/stacks.loom", "modules": [{"import": "./parts.loom", "file": "parts.loom"}]}]}"#.write(to: demos.appendingPathComponent("current/engine-manifest.json"), atomically: true, encoding: .utf8)
        try #"{"format": 1, "pages": []}"#.write(to: demos.appendingPathComponent("current/telegram-manifest.json"), atomically: true, encoding: .utf8)

        let demoRunner = LoomDeveloperDemoRunner(catalog: LoomDemoCatalog(root: demos))
        var previewed: [String] = []
        demoRunner.preview = { previewed.append($0.id) }
        let loaded = expectation(description: "loaded")
        demoRunner.onChange = { if !demoRunner.pages.isEmpty { loaded.fulfill() } }
        demoRunner.load()
        wait(for: [loaded], timeout: 10)
        demoRunner.onChange = nil
        let demoKey = LoomDeveloperDemoRunner.key("stacks")
        demoRunner.run(demoKey)
        XCTAssertEqual(previewed, ["stacks"])
        let projects = studioTestProjects(root: root.appendingPathComponent("developer"), trashIn: root.appendingPathComponent("trash"))
        let project = try demoRunner.duplicate(demoKey, into: projects)
        XCTAssertEqual(try projects.read(project.key, path: "documents/parts.loom"), "func helper() = 1\n")

        let history = LoomDeveloperHistory(projects: projects, runner: LoomDeveloperRunner(projects: projects))
        history.screens = runner
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        for label in ["First", "Second"] {
            let before = runner.draftText(key)
            try runner.save(key, text: bundledSource.replacingOccurrences(of: "Bundled", with: label))
            history.recordScreenDraft("Save", key: key, before: before, after: runner.draftText(key))
        }
        history.undo(); XCTAssertTrue(runner.draftText(key)?.contains("First") == true)
        history.undo(); XCTAssertNil(runner.draftText(key))
        history.createdProject("Dup", project: project)
        history.undo(); XCTAssertNil(projects.project(project.key))
        history.undoManager.redo(); XCTAssertNotNil(projects.project(project.key))

        #if os(macOS)
        let previewSource = "state count = 0\non poke() { count = count + 1; emit(\"poked\", count) }\nVStack { Text(\"Count \\(count)\").id(\"title\") }"
        let pane = LoomPreviewPane(configuration: LoomEditorConfiguration(title: "Preview", source: previewSource, context: LoomUIContext(theme: LoomTheme(colors: [:], isDark: false), localize: { $0 }), prelude: nil, completion: LoomCompletionData()))
        var shown = false
        let ready = expectation(description: "shown")
        pane.onChange = { if pane.preview != nil, !shown { shown = true; ready.fulfill() } }
        pane.update(source: previewSource, immediately: true)
        wait(for: [ready], timeout: 20)
        try pane.setState("count", literal: "5")
        XCTAssertEqual(pane.stateSlots.first?.value, "5")
        _ = pane.preview?.runtime.handle("poke")
        XCTAssertEqual(pane.events.last?.arguments, "6")
        pane.clearEvents(); XCTAssertTrue(pane.events.isEmpty)
        let broken = expectation(description: "error")
        pane.onChange = { if pane.error != nil { broken.fulfill() } }
        pane.update(source: "VStack {", immediately: true)
        wait(for: [broken], timeout: 20)
        pane.onChange = nil; pane.release(); XCTAssertNil(pane.preview)
        #endif
    }

    #if os(macOS) && !LOOM_PORTABLE
    func testAgentWritesBecomeTheOpenDraftUntilApplied() throws {
        let agentHost = LoomDirectoryHost(bundled: { [unowned self] in Dictionary(self.host.screens().map { ($0.id, self.root.appendingPathComponent("Sources/DemoUI/Loom/\($0.id).loom")) }, uniquingKeysWith: { a, _ in a }) },
                                          overrides: root.appendingPathComponent("overrides", isDirectory: true), renderDirectory: root.appendingPathComponent("renders"), prelude: nil,
                                          context: { LoomUIContext(theme: LoomTheme(colors: [:], isDark: false), localize: { $0 }) })
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        agentHost.drafts = (read: { [unowned self] id in self.runner.hasDraft(LoomDeveloperScreenRunner.key(id)) ? self.runner.text(LoomDeveloperScreenRunner.key(id)) : nil },
                            write: { [unowned self] id, source in (try? self.runner.save(LoomDeveloperScreenRunner.key(id), text: source, byAssistant: true)) != nil })
        let tools = LoomAgentTools(host: agentHost)
        XCTAssertEqual(tools.call("loom_edit_screen", ["id": "demo.counter", "edits": [["old": "Bundled", "new": "Agent"]]])["draft"] as? Bool, true)
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
        XCTAssertTrue((tools.call("loom_read_screen", ["id": "demo.counter"])["source"] as? String)?.contains("Agent") == true)
        XCTAssertEqual(tools.call("loom_edit_screen", ["id": "demo.counter", "edits": [["old": "Agent", "new": "Applied"]], "apply": true])["version"] as? Int, 1)
        XCTAssertEqual(try liveTitle("demo.counter"), "Applied")
    }
    #endif
}
