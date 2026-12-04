import AppKit
import AssistantStudioLab
import LoomCore
import LoomPlugins
import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class DeveloperPanelUITests: DeveloperTestCase {
    override var requiresTrustedInstall: Bool { true }
    var pluginPanel: StudioPluginPanel { workbench.pluginPanel }
    var bubble: StudioFloatingBubble { workbench.bubble }

    func element(_ id: String, in view: LoomView) -> Element? {
        view.updateNow()
        return view.elements(where: { $0.style.id == id }, limit: 1).first
    }

    func tap(_ id: String, in view: LoomView, file: StaticString = #filePath, line: UInt = #line) {
        guard let target = element(id, in: view) else {
            XCTFail("no element \(id); texts: \(StudioCapture.texts(view))", file: file, line: line)
            return
        }
        view.tap(target)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
    }

    func type(_ text: String, into id: String, in view: LoomView, file: StaticString = #filePath, line: UInt = #line) {
        view.reveal(id: id, animated: false, flash: false)
        guard let target = element(id, in: view) else {
            XCTFail("no field \(id)", file: file, line: line)
            return
        }
        XCTAssertTrue(view.automationType(text, into: target), file: file, line: line)
        view.updateNow()
    }

    func texts(in view: LoomView) -> [String] {
        view.updateNow()
        return StudioCapture.texts(view)
    }

    func testFloatingBubbleDrawsItsShadowInLoomAndLetsClicksThroughItsMargin() {
        let margin = StudioFloatingBubble.margin
        let card = StudioFloatingBubble.cardSize
        XCTAssertEqual(bubble.view.frame.size, NSSize(width: card.width + 2 * margin, height: card.height + 2 * margin))
        XCTAssertTrue(bubble.view.passesThroughUnpainted)
        bubble.view.updateNow()
        XCTAssertFalse(bubble.view.takesClick(at: CGPoint(x: margin / 2, y: margin / 2)))
        XCTAssertTrue(bubble.view.takesClick(at: CGPoint(x: bubble.view.bounds.midX, y: bubble.view.bounds.midY)))
    }

    func testInvokingFloatingBubbleStreamsEditsWithLoomContextChipAndSupportsUndo() throws {
        XCTAssertFalse(bubble.isOpen)
        XCTAssertTrue(editor.pluginPanel === pluginPanel.view)

        editor.invokeAssistant()
        XCTAssertTrue(bubble.isOpen)
        XCTAssertTrue(editor.isAssistantBubbleActive)
        XCTAssertTrue(bubble.chipTitle.hasPrefix("Working with: "))
        XCTAssertNotNil(element("chip.workingWith", in: bubble.view))
        XCTAssertNotNil(element("chip.detach", in: bubble.view))
        XCTAssertNotNil(element("empty", in: bubble.view))
        XCTAssertNotNil(element("send", in: bubble.view))
        XCTAssertNil(element("stop", in: bubble.view))

        model.append([
            .plan(["Start from the panel starter", "Make the title blue"]),
            .call("addon_new", ["kind": "panel", "name": "Unread"]),
            .pause(0.3),
            .write("documents/main.loom", DeveloperTestCase.blueTitle),
            .say("Готово.")
        ])
        type("Сделай панель, заголовок синим", into: "prompt", in: bubble.view)
        XCTAssertEqual(bubble.promptText, "Сделай панель, заголовок синим")
        tap("send", in: bubble.view)
        XCTAssertEqual(bubble.promptText, "", "sending clears the field")
        XCTAssertTrue(waitUntil(3) { self.element("stop", in: self.bubble.view) != nil }, "Stop replaces Send while the assistant works")
        XCTAssertTrue(texts(in: bubble.view).contains("Сделай панель, заголовок синим"))
        idle()

        XCTAssertTrue(model.requests.first?.prompt.contains("Attached Loom context") == true)
        XCTAssertNotNil(element("send", in: bubble.view))
        XCTAssertTrue(texts(in: bubble.view).contains("Plan"))
        XCTAssertTrue(texts(in: bubble.view).contains("Make the title blue"))
        XCTAssertTrue(texts(in: bubble.view).contains("Wrote documents/main.loom"), "\(texts(in: bubble.view))")
        XCTAssertTrue(texts(in: bubble.view).contains { $0.hasPrefix("Attempt 1: compiles") }, "\(texts(in: bubble.view))")
        XCTAssertNotNil(element("capture:day", in: bubble.view))
        XCTAssertNotNil(element("capture:night", in: bubble.view))
        let seq = try XCTUnwrap(entries(.tool).first { $0.title == "Wrote documents/main.loom" }?.seq)
        XCTAssertNotNil(element("undo:\(seq)", in: bubble.view))
        tap("undo:\(seq)", in: bubble.view)
        idle()
        XCTAssertFalse(main.contains(".color(.blue)"))

        tap("chip.detach", in: bubble.view)
        XCTAssertEqual(bubble.chipTitle, "")
        XCTAssertNil(session.attachedContext)
        tap("bubble.close", in: bubble.view)
        XCTAssertFalse(bubble.isOpen)
        XCTAssertFalse(editor.isAssistantBubbleActive)
    }

    func testStopButtonInBubbleStopsTheAssistantMidWrite() throws {
        startPanel()
        editor.invokeAssistant()
        session.streamer.charactersPerTick = 1
        session.streamer.tick = 0.01
        model.append([.write("documents/main.loom") { $0 + "\nText(\"footer footer footer footer footer footer\").id(\"footer\")\n" }])
        type("add a footer", into: "prompt", in: bubble.view)
        tap("send", in: bubble.view)
        XCTAssertTrue(waitUntil(3) { self.session.streamer.writtenCharacters > 5 && self.element("stop", in: self.bubble.view) != nil })
        tap("stop", in: bubble.view)
        XCTAssertEqual(session.phase, .stopped)
        XCTAssertTrue(waitUntil(2) { self.texts(in: self.bubble.view).contains("Stopped") })
        XCTAssertEqual(editor.source, main)
    }

    func testPluginAndTestsPanelsAreReachableFromBottomPanelAndToolbar() throws {
        editor.openPluginPanel()
        XCTAssertEqual(editor.selectedBottomTab, "plugin")
        XCTAssertNotNil(element("new:panel", in: pluginPanel.view))
        XCTAssertNotNil(element("new:chat_badge", in: pluginPanel.view))
        type("Звёзды", into: "starter.name", in: pluginPanel.view)
        tap("new:widget", in: pluginPanel.view)
        idle()
        XCTAssertEqual(session.projectID, "assistant.zvezdy")
        XCTAssertNotNil(element("file:documents/main.loom", in: pluginPanel.view))
        XCTAssertNotNil(element("file:plugin.json", in: pluginPanel.view))
        XCTAssertNotNil(element("form.name", in: pluginPanel.view))
        XCTAssertNotNil(element("perm:chats.read", in: pluginPanel.view))
        XCTAssertNotNil(element("addEntry:chatListBadge", in: pluginPanel.view))
        XCTAssertNotNil(element("run:widget", in: pluginPanel.view))

        editor.runTests()
        idle()
        XCTAssertEqual(editor.selectedBottomTab, "tests")
        XCTAssertFalse(editor.testResults.isEmpty)
        XCTAssertTrue(editor.testResults.allSatisfy(\.passed))
    }

    func testManifestFormEditsPermissionsReasonsAndExtensionPoints() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        editor.openPluginPanel()
        tap("perm:messages.read", in: pluginPanel.view)
        XCTAssertNotNil(element("form.reason", in: pluginPanel.view), "a new permission asks for its reason")
        XCTAssertTrue(session.studio.draftText(id, path: "plugin.json").map { (try? StudioManifestForm(json: $0))?.problems.contains("Give messages.read a reason; the consent sheet shows it to the user") == true } == true)
        type("Показывать последние сообщения выбранного чата", into: "form.reason", in: pluginPanel.view)
        tap("form.setReason", in: pluginPanel.view)
        var manifest = try XCTUnwrap(StudioJSON.object(Data(studio.draftText(id, path: "plugin.json")!.utf8)))
        let permissions = try XCTUnwrap(manifest["permissions"] as? [[String: Any]])
        XCTAssertEqual(permissions.first { $0["id"] as? String == "messages.read" }?["reason"] as? String, "Показывать последние сообщения выбранного чата")
        type("Unread", into: "form.entryTitle", in: pluginPanel.view)
        tap("addEntry:chatListBadge", in: pluginPanel.view)
        tap("addEntry:timer", in: pluginPanel.view)
        manifest = try XCTUnwrap(StudioJSON.object(Data(studio.draftText(id, path: "plugin.json")!.utf8)))
        let extensions = try XCTUnwrap(manifest["extensions"] as? [[String: Any]])
        XCTAssertEqual(extensions.first { $0["point"] as? String == "chatListBadge" }?["title"] as? String, "Unread")
        XCTAssertEqual(extensions.first { $0["point"] as? String == "timer" }?["interval"] as? Int, 3600)
        tap("removeEntry:timer", in: pluginPanel.view)
        pluginPanel.view.runtime.set("formName", .string(""))
        type("Unread Chats", into: "form.name", in: pluginPanel.view)
        tap("form.save", in: pluginPanel.view)
        let check = agent.perform("addon_check", ["id": id])
        ok(check)
        XCTAssertEqual(check["name"] as? String, "Unread Chats")
        XCTAssertEqual((check["places"] as? [[String: Any]])?.compactMap { $0["point"] as? String }, ["floatingPanel", "chatMenu", "chatListBadge"])
        XCTAssertEqual(studio.editHistory(id).last?.actor, "user")
        XCTAssertTrue(studio.editHistory(id).last?.summary.contains("form") == true)
    }

    func testBuildExportAndInstallButtons() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let folder = root.appendingPathComponent("panel-exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pluginPanel.exportDirectory = folder
        editor.openPluginPanel()
        tap("build", in: pluginPanel.view)
        XCTAssertNotNil(element("built", in: pluginPanel.view))
        tap("export", in: pluginPanel.view)
        let file = folder.appendingPathComponent("unread.loomplugin")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let exported = try LoomPluginPackage(archive: Data(contentsOf: file))
        XCTAssertThrowsError(try registry.prepare(exported))
        tap("install", in: pluginPanel.view)
        idle()
        XCTAssertEqual(user.sheets.map(\.heading), ["Install Unread?"])
        XCTAssertNotNil(registry.record(id))
        XCTAssertTrue(user.confirmations.isEmpty)
        pluginPanel.refresh()
        XCTAssertNotNil(element("rollback", in: pluginPanel.view))
        tap("rollback", in: pluginPanel.view)
        idle()
        XCTAssertEqual(user.confirmations.last, "Remove Unread?")
        XCTAssertNil(registry.record(id))
    }

    func testDeveloperWindowKeepsExportAvailableWhenDraftInstallationIsDisabled() throws {
        studio.environment.allowsDraftInstallation = false
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        editor.openPluginPanel()
        XCTAssertNotNil(element("build", in: pluginPanel.view))
        XCTAssertNotNil(element("export", in: pluginPanel.view))
        XCTAssertNil(element("install", in: pluginPanel.view))
        XCTAssertEqual(editor.toolbarActions?.state?().install, .disabled)
        let folder = root.appendingPathComponent("unsigned-exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pluginPanel.exportDirectory = folder
        tap("build", in: pluginPanel.view)
        XCTAssertNotNil(element("built", in: pluginPanel.view))
        tap("export", in: pluginPanel.view)
        let file = folder.appendingPathComponent("unread.loomplugin")
        XCTAssertNoThrow(try LoomPluginPackage(archive: Data(contentsOf: file)))
        session.install()
        let result = agent.perform("addon_apply", ["id": id, "summary": "Install draft"])
        XCTAssertEqual(result["ok"] as? Bool, false)
        XCTAssertTrue(user.sheets.isEmpty)
        XCTAssertNil(registry.record(id))
    }

    func testAssetsLocalizationAndNetworkAllowlistInPluginPanel() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        pluginPanel.importAssetSource = { ("icon.png", png) }
        editor.openPluginPanel()
        tap("addL10n", in: pluginPanel.view)
        XCTAssertEqual(session.currentPath, "l10n/en.json")
        XCTAssertTrue(editor.source.contains("\"title\""))
        tap("importAsset", in: pluginPanel.view)
        XCTAssertTrue(session.files.contains("assets/icon.png"))
        let beforeAssetTap = editor.source
        tap("file:assets/icon.png", in: pluginPanel.view)
        XCTAssertEqual(editor.source, beforeAssetTap)
        XCTAssertTrue(session.entries.contains { $0.kind == .notice && $0.title.contains("Image(\"icon.png\")") })
        XCTAssertNotNil(element("form.networkHost", in: pluginPanel.view))
        type("api.example.com", into: "form.networkHost", in: pluginPanel.view)
        tap("form.addHost", in: pluginPanel.view)
        XCTAssertNotNil(element("form.reason", in: pluginPanel.view))
        type("Fetch exchange rates", into: "form.reason", in: pluginPanel.view)
        tap("form.setReason", in: pluginPanel.view)
        tap("required:network:api.example.com", in: pluginPanel.view)
        let manifest = try XCTUnwrap(StudioJSON.object(Data(studio.draftText(id, path: "plugin.json")!.utf8)))
        let permission = (manifest["permissions"] as? [[String: Any]])?.first { $0["id"] as? String == "network:api.example.com" }
        XCTAssertEqual(permission?["required"] as? Bool, true)
        XCTAssertEqual(permission?["reason"] as? String, "Fetch exchange rates")
        let folder = root.appendingPathComponent("asset-exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        pluginPanel.exportDirectory = folder
        tap("export", in: pluginPanel.view)
        let exported = folder.appendingPathComponent("unread.loomplugin")
        let members = try LoomPluginArchive.files(Data(contentsOf: exported))
        XCTAssertTrue(members.keys.contains("assets/icon.png"))
        XCTAssertTrue(members.keys.contains("l10n/en.json"))
        XCTAssertFalse(members.keys.contains { $0.hasPrefix("tests/") || $0.hasSuffix(".loomb") })
        tap("perm:network:api.example.com", in: pluginPanel.view)
        let cleared = try XCTUnwrap(StudioJSON.object(Data(studio.draftText(id, path: "plugin.json")!.utf8)))
        XCTAssertFalse((cleared["permissions"] as? [[String: Any]])?.contains { $0["id"] as? String == "network:api.example.com" } ?? true)
    }

    func testTestsBottomPanelFixWithAIOpensBubbleWithFailingTestContextAndRepairs() throws {
        startPanel()
        let broken = main.replacingOccurrences(of: #"Header(text: "Unread")"#, with: #"Header(text: "Wrong")"#)
        editor.setSource(broken)
        session.flushUserEdits()
        editor.runTests()
        idle()
        XCTAssertEqual(editor.selectedBottomTab, "tests")
        XCTAssertTrue(editor.testResults.contains { !$0.passed })
        model.append([
            .dynamic { context in
                XCTAssertTrue(context.request.problems.contains { $0.contains("lists chats with unread messages") }, "\(context.request.problems)")
                return [.write("documents/main.loom") { $0.replacingOccurrences(of: #"Header(text: "Wrong")"#, with: #"Header(text: "Unread")"#) }]
            }
        ])
        editor.onFixTestFailure?(editor.testResults.first { !$0.passed })
        idle()
        XCTAssertTrue(bubble.isOpen)
        XCTAssertEqual(session.attachedContext?.zone, .testResult)
        XCTAssertTrue(bubble.chipTitle.hasPrefix("Working with: Failed · "))
        XCTAssertTrue(main.contains(#"Header(text: "Unread")"#))
        XCTAssertEqual(session.phase, .idle)
    }

    func testDeveloperLabCapturesCompleteFloatingBubbleAndBottomPanelWorkflow() throws {
        let out = root.appendingPathComponent("lab-shots", isDirectory: true)
        let result = try StudioDeveloperLab.capture(outDir: out.path)
        let expected = [
            "assistant-streaming-day.png",
            "assistant-repaired-day.png",
            "assistant-repaired-night.png",
            "assistant-plugin-form.png",
            "assistant-tests-tab.png",
            "assistant-stage-badge.png",
            "assistant-stage-panel.png"
        ]
        XCTAssertEqual(result.files, expected)
        for name in expected {
            let data = try Data(contentsOf: out.appendingPathComponent(name))
            XCTAssertGreaterThan(data.count, 5000, name)
            XCTAssertNotNil(NSImage(data: data), name)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.exportedPackage.path))
        XCTAssertEqual(result.consentSheets, ["Install Unread?"])
        XCTAssertEqual(result.attempts.count, 3)
        XCTAssertGreaterThanOrEqual(result.testCount, 2)
    }

    func testRunOpensTheEntryInTheSandboxStage() throws {
        startPanel()
        var ran: [String] = []
        pluginPanel.onRun = { ran.append($0) }
        editor.openPluginPanel()
        tap("run:panel", in: pluginPanel.view)
        XCTAssertEqual(ran, ["panel"])
        pluginPanel.onRun = nil
        tap("run:panel", in: pluginPanel.view)
        let stage = try XCTUnwrap(pluginPanel.stage)
        XCTAssertTrue(stage.window.isVisible)
        let view = try XCTUnwrap(stage.stage.pluginView)
        XCTAssertTrue(StudioCapture.texts(view).contains("Unread"))
        stage.close()
        XCTAssertNil(stage.stage.pluginView)
    }
}

final class DeveloperStageTests: StudioTestCase {
    func package(_ kind: String) throws -> LoomPluginPackage {
        let id = "assistant.stage-" + kind.replacingOccurrences(of: "_", with: "-")
        ok(agent.perform("addon_new", ["kind": kind, "name": "Stage", "id": id]))
        return try studio.compilePackage(id)
    }

    func testPanelsAndWidgetsOpenAtTheirSizeWithTheSampleAccount() throws {
        let stage = try StudioStage(package: try package("panel"))
        try stage.open(entry: "panel", dark: false)
        XCTAssertEqual(stage.size, CGSize(width: 360, height: 480))
        let view = try XCTUnwrap(stage.pluginView)
        XCTAssertTrue(StudioCapture.texts(view).contains("Design Team"), "\(StudioCapture.texts(view))")
        stage.chrome.updateNow()
        XCTAssertTrue(view.isDescendant(of: stage.chrome), "the plugin view is the chrome document's Media slot")
        let widget = try StudioStage(package: try package("widget"))
        try widget.open(entry: nil, dark: true)
        XCTAssertNotNil(widget.pluginView)
        XCTAssertEqual(widget.size.width, 290)
    }

    func testALongLogNeverPushesThePluginOutOfTheWindow() throws {
        let stage = try StudioStage(package: try package("panel"))
        try stage.open(entry: "panel", dark: false)
        for _ in 0..<12 { try stage.activate() }
        XCTAssertGreaterThan(stage.log.count, 8)
        stage.chrome.frame = CGRect(origin: .zero, size: stage.contentSize)
        stage.chrome.updateNow()
        let view = try XCTUnwrap(stage.pluginView)
        let frame = stage.chrome.convert(view.bounds, from: view)
        XCTAssertTrue(stage.chrome.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(frame) in \(stage.chrome.bounds)")
    }

    func testTheWindowHeightIsTheMeasuredChromeStackPlusThePlugin() throws {
        let stage = try StudioStage(package: try package("panel"))
        try stage.open(entry: "panel", dark: false)
        let withLog = stage.contentSize
        stage.chrome.updateNow()
        let stack = try XCTUnwrap(stage.chrome.element(id: "stage.chrome"))
        XCTAssertEqual(withLog.height, ceil(stack.frame.height) + stage.size.height + 14, accuracy: 0.5)
        let before = stack.frame.height
        for _ in 0..<4 { try stage.activate() }
        stage.chrome.updateNow()
        let grown = try XCTUnwrap(stage.chrome.element(id: "stage.chrome"))
        XCTAssertGreaterThan(grown.frame.height, before)
        XCTAssertEqual(stage.contentSize.height, ceil(grown.frame.height) + stage.size.height + 14, accuracy: 0.5)
        stage.close()
        XCTAssertEqual(stage.contentSize.width, max(420, stage.size.width + 28))
    }

    func testAWidePageWithAWrappedLogLineFitsItsWindowAndKeepsTheChromeFrame() throws {
        let stage = try StudioStage(package: try package("page"))
        try stage.open(entry: nil, dark: false)
        XCTAssertEqual(stage.size.width, 640)
        let wrapped = Array(repeating: "wrapping", count: 30).joined(separator: " ")
        XCTAssertEqual(stage.sandbox.runtime.copyTextAction?(wrapped), true)
        let frameBefore = stage.chrome.frame
        let content = stage.contentSize
        XCTAssertEqual(content.width, 668)
        XCTAssertEqual(stage.chrome.frame, frameBefore)
        stage.chrome.frame = CGRect(origin: .zero, size: content)
        stage.chrome.updateNow()
        let stack = try XCTUnwrap(stage.chrome.element(id: "stage.chrome"))
        let log = try XCTUnwrap(stage.chrome.element(id: "stage.log"))
        XCTAssertLessThanOrEqual(log.frame.maxY + 14, stack.frame.height + 0.5)
        XCTAssertEqual(content.height, ceil(stack.frame.height) + stage.size.height + 14, accuracy: 0.5)
        let view = try XCTUnwrap(stage.pluginView)
        let frame = stage.chrome.convert(view.bounds, from: view)
        XCTAssertTrue(stage.chrome.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(frame) in \(stage.chrome.bounds)")
    }

    func testMenusBadgesCommandsAndBackgroundEntries() throws {
        let menu = try StudioStage(package: try package("menu_action"))
        try menu.open(entry: nil, dark: false)
        XCTAssertNil(menu.pluginView, "a menu entry waits for its menu item")
        XCTAssertTrue(StudioCapture.texts(menu.chrome).contains("Context menu"))
        try menu.activate()
        XCTAssertNotNil(menu.pluginView)

        let badge = try StudioStage(package: try package("chat_badge"))
        try badge.open(entry: nil, dark: false)
        XCTAssertFalse(badge.badges.isEmpty, "the badge shows on sample chat rows")
        XCTAssertTrue(StudioCapture.texts(badge.chrome).contains("Design Team"))

        let command = try StudioStage(package: try package("command"))
        try command.open(entry: nil, dark: false)
        XCTAssertTrue(StudioCapture.texts(command.chrome).contains { $0.hasPrefix("/") })
        try command.activate()
        XCTAssertNotNil(command.pluginView)

        let automation = try StudioStage(package: try package("automation"))
        try automation.open(entry: nil, dark: false)
        let run = automation.runBackground()
        XCTAssertEqual(run["ok"] as? Bool, true, "\(run)")
        XCTAssertTrue(automation.log.contains { $0.hasPrefix("ran in") }, "\(automation.log)")
    }

    func testTheSandboxNeverWritesOrOpensURLs() throws {
        let stage = try StudioStage(package: try package("confirmed_action"))
        try stage.open(entry: nil, dark: false)
        if stage.pluginView == nil { try stage.activate() }
        let view = try XCTUnwrap(stage.pluginView)
        if let button = view.elements(where: { $0.kind == .button }, limit: 4).last {
            view.tap(button)
            _ = waitUntil(1) { !stage.log.filter { $0.contains("sandbox") }.isEmpty }
        }
        XCTAssertTrue(user.writeProposals.isEmpty, "the stage has no write backend; writes only happen in the app after its own confirmation")
    }
}

final class DeveloperUnitTests: XCTestCase {
    override func setUp() { StudioLabEnvironment.installFixtureMetadata() }

    func testLineDiffProducesMinimalHunks() {
        let old = "a\nb\nc\nd\n"
        let new = "a\nB\nc\nd\ne\n"
        let hunks = StudioDiff.hunks(old, new)
        XCTAssertEqual(hunks, [StudioHunk(oldStart: 1, oldCount: 1, newLines: ["B\n"]), StudioHunk(oldStart: 4, oldCount: 0, newLines: ["e\n"])])
        XCTAssertEqual(StudioDiff.stats(old, new).added, 2)
        XCTAssertEqual(StudioDiff.hunks("", "x"), [StudioHunk(oldStart: 0, oldCount: 0, newLines: ["x"])])
        XCTAssertTrue(StudioDiff.hunks("same", "same").isEmpty)
    }

    func testScriptedModelReadsJSONScripts() throws {
        let json = #"{"turns": [[{"plan": ["One"]}, {"say": "Hi"}, {"call": "addon_new", "args": {"kind": "panel", "name": "X"}}, {"write": "documents/main.loom", "replace": ["a", "b"]}, {"write": "documents/main.loom", "insertAfter": "VStack", "insert": "    Text(\"y\")\n"}]]}"#
        let model = try StudioScriptedModel(json: Data(json.utf8))
        XCTAssertEqual(model.remainingTurns, 1)
        XCTAssertThrowsError(try StudioScriptedModel(json: Data(#"{"turns": [[{"dance": 1}]]}"#.utf8)))
    }

    func testManifestFormValidatesLikeTheInstaller() throws {
        var form = try StudioManifestForm(json: #"{"id": "assistant.x", "name": "X", "version": "1.0.0", "documents": {"main": "documents/main.loom"}, "permissions": [], "extensions": [{"id": "panel", "point": "floatingPanel", "document": "main", "title": "X"}]}"#)
        XCTAssertEqual(form.problems, [])
        form.addEntry(point: "newMessage", title: "")
        XCTAssertTrue(form.permissions.contains { $0.id == "messages.read" }, "event points add their required permission")
        XCTAssertTrue(form.problems.contains("Give messages.read a reason; the consent sheet shows it to the user"))
        form.setReason("Watch for mentions", for: "messages.read")
        XCTAssertEqual(form.problems, [])
        form.version = "1.0"
        XCTAssertFalse(form.problems.isEmpty)
    }
}
