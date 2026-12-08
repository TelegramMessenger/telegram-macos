import AssistantStudioLab
import Foundation
import LoomCompiler
import LoomCore
import LoomTools
import LoomUI
import XCTest
@testable import AssistantStudio

final class LoomDeveloperKindsTests: XCTestCase {
    private var root: URL!
    private var resolver: LoomScreenResolver!
    private var host: LoomDeveloperResolverScreens!
    private var runner: LoomDeveloperScreenRunner!

    private let bundledSource = """
    state count = 0

    VStack {
        Text("Bundled").id("title")
    }
    """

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
        let bundled = try resolver.compile(bundledSource)
        let (document, _) = resolver.resolve(id: id, bundled: bundled)
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), libraries: .standard, trust: .user)
        _ = runtime.flush()
        var title: String?
        runtime.root.forEachDescendant { element in
            if element.style.id == "title" { title = element.style.text }
        }
        return title
    }

    func testScreenOverrideReloadsUsingModulesBesideItsBaseline() throws {
        let screens = root.appendingPathComponent("Sources/PartsUI/Loom", isDirectory: true)
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        let part = """
        component PartTitle(text) {
            Text(text).id("title")
        }
        """
        let screen = """
        import "./parts.row.loom"
        state count = 0

        VStack {
            PartTitle(text: "Bundled")
        }
        """
        try part.write(to: screens.appendingPathComponent("parts.row.loom"), atomically: true, encoding: .utf8)
        try screen.write(to: screens.appendingPathComponent("parts.screen.loom"), atomically: true, encoding: .utf8)
        let parts = LoomDeveloperResolverScreens(resolver: { [unowned self] in self.resolver }, bundled: {
            ["parts.screen": screens.appendingPathComponent("parts.screen.loom")]
        })
        XCTAssertEqual(parts.check(id: "parts.screen", source: screen), [])
        let edited = screen.replacingOccurrences(of: "\"Bundled\"", with: "\"Edited\"")
        try parts.apply(id: "parts.screen", source: edited)
        let overrides = try XCTUnwrap(resolver.directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: overrides.appendingPathComponent("parts.row.loom").path))
        resolver.baselineSource = { screens.appendingPathComponent($0 + ".loom") }
        let document = try resolver.compileOverride(id: "parts.screen", data: Data(edited.utf8))
        XCTAssertFalse(document.state.isEmpty)
        XCTAssertEqual(parts.check(id: "parts.screen", source: edited), [])
    }

    func testKindsAreReadFromTheKey() {
        XCTAssertEqual(LoomDeveloperKind.of("/Users/me/Projects/clock"), .addon)
        XCTAssertEqual(LoomDeveloperKind.of(LoomDeveloperScreenRunner.key("chat.list")), .screen)
        XCTAssertEqual(LoomDeveloperKind.of(LoomDeveloperKind.demo.key("layout")), .demo)
        XCTAssertEqual(LoomDeveloperKind.id(LoomDeveloperScreenRunner.key("chat.list")), "chat.list")
    }

    func testScreensListTheBundledSourcesWithTheirGroupAndLock() {
        let screens = host.screens()
        XCTAssertEqual(screens.map(\.id), ["demo.counter", "locked.screen"])
        XCTAssertEqual(screens.first?.group, "DemoUI")
        XCTAssertNil(screens.first?.refusal)
        XCTAssertNotNil(screens.last?.refusal)
    }

    func testAHandEditAppliesLiveOnRunAndRevertRestoresTheBundledScreen() throws {
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        XCTAssertEqual(runner.text(key), bundledSource)
        let edited = bundledSource.replacingOccurrences(of: "Text(\"Bundled\")", with: "Text(\"Edited\")")
        try runner.save(key, text: edited)
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")

        runner.run(key)
        XCTAssertEqual(runner.phase, .running)
        XCTAssertFalse(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Edited")
        XCTAssertEqual(host.screen("demo.counter")?.overridden, true)
        XCTAssertEqual(runner.history(key).count, 1)

        let again = edited.replacingOccurrences(of: "Edited", with: "Live")
        try runner.save(key, text: again)
        XCTAssertEqual(try liveTitle("demo.counter"), "Live")
        XCTAssertEqual(runner.history(key).count, 2)

        try runner.revert(key)
        XCTAssertEqual(runner.phase, .stopped)
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
        XCTAssertEqual(runner.text(key), bundledSource)
    }

    func testAnAssistantDraftIsNotAppliedUntilRun() throws {
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        runner.run(key)
        let drafted = bundledSource.replacingOccurrences(of: "Bundled", with: "From the assistant")
        try runner.save(key, text: drafted, byAssistant: true)
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
        XCTAssertTrue(runner.log.last?.text.contains("not applied") == true)
        XCTAssertTrue(runner.assistantContext(key, file: "demo.counter.loom", dirty: false)?.contains("Change not applied yet") == true)

        runner.run(key)
        XCTAssertEqual(try liveTitle("demo.counter"), "From the assistant")
    }

    func testDiscardingADraftGoesBackToTheLastAppliedVersion() throws {
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        let applied = bundledSource.replacingOccurrences(of: "Bundled", with: "Applied")
        try runner.save(key, text: applied)
        runner.run(key)
        runner.stop()
        try runner.save(key, text: applied.replacingOccurrences(of: "Applied", with: "Draft"))
        XCTAssertTrue(runner.text(key).contains("Draft"))
        runner.discardDraft(key)
        XCTAssertEqual(runner.text(key), applied)
        XCTAssertEqual(try liveTitle("demo.counter"), "Applied")
    }

    func testABrokenContractFailsTheRunAndKeepsTheAppliedScreen() throws {
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        try runner.save(key, text: "VStack { Text(\"No state\").id(\"title\") }")
        runner.run(key)
        XCTAssertEqual(runner.phase, .failed)
        XCTAssertFalse(runner.diagnostics.isEmpty)
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
    }

    func testALockedScreenIsRefused() {
        let key = LoomDeveloperScreenRunner.key("locked.screen")
        XCTAssertThrowsError(try runner.save(key, text: bundledSource + "\n"))
        runner.run(key)
        XCTAssertEqual(runner.phase, .failed)
        XCTAssertNil(resolver.overrideURL(id: "locked.screen"))
        XCTAssertThrowsError(try runner.revert(key))
    }

    func testADemoOpensReadOnlyAndDuplicatesAsAnAddonProject() throws {
        let demos = root.appendingPathComponent("demos", isDirectory: true)
        let current = demos.appendingPathComponent("current/engine", isDirectory: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        let source = "import parts from \"./parts.loom\"\n\nScreen {\n    Header(text: \"Stacks\")\n}\n"
        try source.write(to: current.appendingPathComponent("stacks.loom"), atomically: true, encoding: .utf8)
        try "func helper() = 1\n".write(to: current.appendingPathComponent("parts.loom"), atomically: true, encoding: .utf8)
        let manifest = #"{"format": 1, "pages": [{"id": "stacks", "section": "Layout", "title": "Stacks", "summary": "VStack and HStack", "path": "engine/stacks.loom", "modules": [{"import": "./parts.loom", "file": "parts.loom"}]}]}"#
        try manifest.write(to: demos.appendingPathComponent("current/engine-manifest.json"), atomically: true, encoding: .utf8)
        try #"{"format": 1, "pages": []}"#.write(to: demos.appendingPathComponent("current/telegram-manifest.json"), atomically: true, encoding: .utf8)

        let runner = LoomDeveloperDemoRunner(catalog: LoomDemoCatalog(root: demos))
        var previewed: [String] = []
        runner.preview = { previewed.append($0.id) }
        let loaded = expectation(description: "loaded")
        runner.onChange = { if !runner.pages.isEmpty { loaded.fulfill() } }
        runner.load()
        wait(for: [loaded], timeout: 10)
        runner.onChange = nil

        let key = LoomDeveloperDemoRunner.key("stacks")
        XCTAssertEqual(LoomDeveloperKind.of(key), .demo)
        XCTAssertEqual(runner.text(key), source)
        runner.run(key)
        XCTAssertEqual(previewed, ["stacks"])
        XCTAssertEqual(runner.phase(of: key), .running)

        let projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer"))
        let project = try runner.duplicate(key, into: projects)
        XCTAssertEqual(project.name, "Stacks")
        XCTAssertEqual(try projects.read(project.key, path: "documents/main.loom"), source)
        XCTAssertEqual(try projects.read(project.key, path: "documents/parts.loom"), "func helper() = 1\n")
        XCTAssertEqual(LoomDeveloperKind.of(project.key), .addon)
    }

    func testScreenDraftsAndDemoDuplicationAreUndoable() throws {
        let projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer"))
        let history = LoomDeveloperHistory(projects: projects, runner: LoomDeveloperRunner(projects: projects))
        history.screens = runner
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        let first = bundledSource.replacingOccurrences(of: "Bundled", with: "First")
        let second = bundledSource.replacingOccurrences(of: "Bundled", with: "Second")
        for text in [first, second] {
            let before = runner.draftText(key)
            try runner.save(key, text: text)
            history.recordScreenDraft("Save demo.counter", key: key, before: before, after: runner.draftText(key))
        }
        XCTAssertEqual(history.undoTitle, "Save demo.counter")
        history.undo()
        XCTAssertEqual(runner.draftText(key), first)
        history.undo()
        XCTAssertNil(runner.draftText(key))
        XCTAssertEqual(runner.text(key), bundledSource)
        history.redo()
        XCTAssertEqual(runner.draftText(key), first)

        let project = try projects.create(kind: "empty", name: "Stacks")
        history.createdProject("Duplicate Stacks", project: project)
        history.undo()
        XCTAssertNil(projects.project(project.key))
        history.redo()
        XCTAssertNotNil(projects.project(project.key))
    }

    func testThePreviewPaneReportsStateEventsAndTheTree() throws {
        let source = "state count = 0\n\non poke() {\n    count = count + 1\n    emit(\"poked\", count)\n}\n\nVStack {\n    Text(\"Count \\(count)\").id(\"title\")\n}\n"
        let config = LoomEditorConfiguration(title: "Preview", source: source, context: LoomUIContext(theme: LoomTheme(colors: [:], isDark: false), localize: { $0 }), prelude: nil, completion: LoomCompletionData())
        let pane = LoomPreviewPane(configuration: config)
        var shown = false
        let ready = expectation(description: "shown")
        pane.onChange = {
            if pane.preview != nil, !shown {
                shown = true
                ready.fulfill()
            }
        }
        pane.update(source: source, immediately: true)
        wait(for: [ready], timeout: 20)
        XCTAssertNil(pane.error)
        XCTAssertEqual(pane.stateSlots.map(\.name), ["count"])
        XCTAssertEqual(pane.stateSlots.first?.value, "0")
        try pane.setState("count", literal: "5")
        XCTAssertEqual(pane.stateSlots.first?.value, "5")
        XCTAssertTrue(pane.treeRows.contains { $0.identifier == "title" && $0.depth == 1 })
        _ = pane.preview?.runtime.handle("poke")
        XCTAssertEqual(pane.events.last?.name, "poked")
        XCTAssertEqual(pane.events.last?.arguments, "6")
        pane.clearEvents()
        XCTAssertTrue(pane.events.isEmpty)

        let broken = expectation(description: "error")
        pane.onChange = { if pane.error != nil { broken.fulfill() } }
        pane.update(source: "VStack {", immediately: true)
        wait(for: [broken], timeout: 20)
        pane.onChange = nil
        pane.release()
        XCTAssertNil(pane.preview)
    }

    func testAgentWritesBecomeTheOpenDraftUntilApplied() throws {
        let overrides = root.appendingPathComponent("overrides", isDirectory: true)
        let agentHost = LoomDirectoryHost(bundled: { [unowned self] in Dictionary(self.host.screens().map { ($0.id, self.root.appendingPathComponent("Sources/DemoUI/Loom/\($0.id).loom")) }, uniquingKeysWith: { a, _ in a }) },
                                          overrides: overrides, renderDirectory: root.appendingPathComponent("renders"), prelude: nil,
                                          context: { LoomUIContext(theme: LoomTheme(colors: [:], isDark: false), localize: { $0 }) })
        let key = LoomDeveloperScreenRunner.key("demo.counter")
        agentHost.drafts = (read: { [unowned self] id in self.runner.hasDraft(LoomDeveloperScreenRunner.key(id)) ? self.runner.text(LoomDeveloperScreenRunner.key(id)) : nil },
                            write: { [unowned self] id, source in (try? self.runner.save(LoomDeveloperScreenRunner.key(id), text: source, byAssistant: true)) != nil })
        let tools = LoomAgentTools(host: agentHost)
        let drafted = tools.call("loom_edit_screen", ["id": "demo.counter", "edits": [["old": "Bundled", "new": "Agent"]]])
        XCTAssertEqual(drafted["draft"] as? Bool, true, "\(drafted)")
        XCTAssertTrue(runner.hasDraft(key))
        XCTAssertEqual(try liveTitle("demo.counter"), "Bundled")
        let read = tools.call("loom_read_screen", ["id": "demo.counter"])
        XCTAssertEqual(read["draft"] as? Bool, true)
        XCTAssertTrue((read["source"] as? String)?.contains("Agent") == true)

        let applied = tools.call("loom_edit_screen", ["id": "demo.counter", "edits": [["old": "Agent", "new": "Applied by agent"]], "apply": true])
        XCTAssertEqual(applied["version"] as? Int, 1, "\(applied)")
        XCTAssertEqual(try liveTitle("demo.counter"), "Applied by agent")
    }
}
