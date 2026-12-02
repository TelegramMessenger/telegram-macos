import AppKit
import CryptoKit
import LoomAssetServer
import LoomCompiler
import LoomCore
@_spi(LoomPluginTools) import LoomPlugins
import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

class DeveloperTestCase: StudioTestCase {
    var model: StudioScriptedModel!
    var workbench: StudioWorkbench!
    var editor: LoomEditorView!
    var window: NSWindow!
    var session: StudioDeveloperSession { workbench.session }
    var sources: [String] = []
    var marks = 0
    var editorObservation: LoomEditorObservation?

    override func setUpWithError() throws {
        try super.setUpWithError()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
        _ = NSApplication.shared
        model = StudioScriptedModel(turns: [], tick: 0.001)
        model.charactersPerTick = 40
        workbench = StudioWorkbench(studio: studio, model: model)
        workbench.session.streamer.charactersPerTick = 24
        workbench.session.streamer.tick = 0.001
        workbench.session.streamer.removalPause = 0.001
        workbench.session.syncDelay = 0.01
        editor = LoomEditorView(workbench.configuration(), frame: NSRect(x: 0, y: 0, width: 1400, height: 820))
        window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        editorObservation = editor.observe { [weak self] editor, change in
            guard let self, change == .source else { return }
            self.sources.append(editor.source)
            if editor.assistantMarks.caretVisible { self.marks += 1 }
        }
    }

    override func tearDownWithError() throws {
        editorObservation = nil
        workbench?.session.stop()
        window?.close()
        window = nil
        editor = nil
        workbench = nil
        try super.tearDownWithError()
    }

    func idle(_ timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let reached = waitUntil(timeout) { [self] in
            !session.isBusy && !session.streamer.isStreaming && !session.entries.contains { $0.status == "running" }
        }
        XCTAssertTrue(reached, "still \(session.phase.rawValue): \(session.entries.map { "\($0.kind.rawValue) \($0.status) \($0.title)" })", file: file, line: line)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func entries(_ kind: StudioDeveloperSession.Entry.Kind) -> [StudioDeveloperSession.Entry] {
        session.entries.filter { $0.kind == kind }
    }

    var main: String { studio.draftText(session.projectID ?? "", path: "documents/main.loom") ?? "" }

    static let blueTitle: (String) -> String = {
        $0.replacingOccurrences(of: #".id("title")"#, with: #".color(.blue).id("title")"#)
    }

    func startPanel(_ prompt: String = "Сделай панель с непрочитанными чатами") {
        model.append([
            .plan(["Start from the panel starter", "Make the title blue", "Check and test it"]),
            .say("Starting a panel with your unread chats. "),
            .call("addon_new", ["kind": "panel", "name": "Unread"]),
            .write("documents/main.loom", Self.blueTitle),
            .say("Done: the title is blue now.")
        ])
        session.send(prompt)
        idle()
    }
}

final class DeveloperSessionTests: DeveloperTestCase {
    func testPromptStreamsEditsIntoTheEditorAndThePreviewFollows() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        XCTAssertEqual(id, "assistant.unread")
        XCTAssertTrue(main.contains(".color(.blue)"))
        XCTAssertEqual(editor.source, main)
        XCTAssertGreaterThan(sources.count, 10, "the edits arrive in many small steps")
        XCTAssertTrue(sources.contains { !$0.isEmpty && $0 != main && main.hasPrefix($0) }, "the starter was typed out from the top")
        XCTAssertGreaterThan(marks, 5, "the assistant caret and the inserted-text marks are shown while writing")
        XCTAssertTrue(waitUntil(2) { !self.editor.assistantMarks.caretVisible }, "marks clear after writing")
        XCTAssertTrue(waitUntil(5) { self.editor.compiledCurrentSource })
        XCTAssertTrue(StudioCapture.texts(try XCTUnwrap(editor.preview)).contains("Unread"))
        let plan = try XCTUnwrap(entries(.plan).last)
        XCTAssertEqual(plan.items.map(\.text), ["Start from the panel starter", "Make the title blue", "Check and test it"])
        XCTAssertTrue(plan.items.allSatisfy(\.done))
        let attempt = try XCTUnwrap(entries(.attempt).last)
        XCTAssertEqual(attempt.status, "passed", attempt.detail)
        XCTAssertTrue(attempt.title.contains("compiles, 2 tests passed"), attempt.title)
        let capture = try XCTUnwrap(entries(.capture).last)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(capture.day)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(capture.night)))
        let tools = entries(.tool).map(\.title)
        XCTAssertTrue(tools.contains("Started from the panel starter"), "\(tools)")
        XCTAssertTrue(tools.contains("Wrote documents/main.loom"), "\(tools)")
        XCTAssertTrue(tools.contains("Compiled in the sandbox"), "\(tools)")
        XCTAssertTrue(tools.contains("Ran tests"), "\(tools)")
        XCTAssertEqual(entries(.assistant).last?.title, "Starting a panel with your unread chats. Done: the title is blue now.")
        XCTAssertEqual(studio.editHistory(id).map(\.actor), ["assistant", "assistant"])
        XCTAssertNotNil(entries(.tool).first { $0.title == "Wrote documents/main.loom" }?.seq)
        XCTAssertTrue(model.requests[0].prompt.contains("User: Сделай панель с непрочитанными чатами"))
        XCTAssertTrue(model.requests[0].prompt.contains("[Loom developer window]"))
    }

    func testSelfRepairFixesACompileErrorAndShowsEachAttempt() throws {
        startPanel()
        model.append([
            .say("Adding a chart. "),
            .write("documents/main.loom") { $0.replacingOccurrences(of: "    SectionGap()\n", with: "    Chartt(type: .bars)\n    SectionGap()\n") }
        ])
        model.append([
            .dynamic { context in
                XCTAssertEqual(context.request.kind, .repair(attempt: 2))
                XCTAssertTrue(context.request.problems.joined().contains("documents/main.loom:"), "\(context.request.problems)")
                return [.say("Fixing the typo. "), .write("documents/main.loom") { $0.replacingOccurrences(of: "Chartt(type: .bars)\n    ", with: "PieChart([[\"id\": \"a\", \"count\": 2, \"color\": \"blue\"]]).frame(height: 120).id(\"chart\")\n    ") }]
            }
        ])
        session.send("добавь график")
        idle()
        let attempts = entries(.attempt)
        XCTAssertEqual(attempts.count, 3, attempts.map(\.title).joined(separator: "; "))
        XCTAssertEqual(attempts[1].status, "failed")
        XCTAssertTrue(attempts[1].title.hasPrefix("Attempt 1: 1 problem"), attempts[1].title)
        XCTAssertTrue(attempts[1].detail.contains("documents/main.loom:"), attempts[1].detail)
        XCTAssertEqual(attempts[2].status, "passed", attempts[2].detail)
        XCTAssertTrue(attempts[2].title.hasPrefix("Attempt 2: compiles"), attempts[2].title)
        XCTAssertTrue(main.contains("PieChart"))
        XCTAssertEqual(editor.source, main)
        XCTAssertEqual(model.requests.count, 3)
        XCTAssertTrue(model.requests[2].prompt.contains("Attempt 2 of 4"))
        XCTAssertEqual(session.phase, .idle)
    }

    func testFailingTestIsReportedToTheModelUntilTheAttemptsRunOut() throws {
        startPanel()
        session.maxRepairAttempts = 1
        let rename: StudioScriptedModel.Step = .write("documents/main.loom") { $0.replacingOccurrences(of: #"Header(text: "Unread")"#, with: #"Header(text: "Непрочитанные")"#) }
        model.append([rename])
        model.append([
            .dynamic { context in
                XCTAssertTrue(context.request.problems.contains { $0.contains("lists chats with unread messages") }, "\(context.request.problems)")
                return [.say("Trying again.")]
            }
        ])
        session.send("переименуй заголовок")
        idle()
        let attempts = entries(.attempt).suffix(2)
        XCTAssertEqual(attempts.map(\.status), ["failed", "failed"])
        XCTAssertTrue(attempts.first!.detail.contains("test \"lists chats with unread messages\""), attempts.first!.detail)
        XCTAssertEqual(session.phase, .failed)
        XCTAssertTrue(entries(.notice).last?.title.hasPrefix("Still failing after 2 attempts") == true)
    }

    func testStopMidStreamThenEditByHandAndContinueTheConversation() throws {
        startPanel()
        session.streamer.charactersPerTick = 1
        session.streamer.tick = 0.005
        model.append([.write("documents/main.loom") { $0 + "\nText(\"A long footer that takes a while to type out character by character\").font(size: 11).id(\"footer\")\n" }])
        session.send("add a footer")
        XCTAssertTrue(waitUntil(5) { self.session.streamer.isStreaming && self.session.streamer.writtenCharacters > 20 })
        XCTAssertFalse(editor.isCodeEditable)
        session.stop()
        XCTAssertEqual(session.phase, .stopped)
        XCTAssertTrue(editor.isCodeEditable)
        XCTAssertEqual(editor.source, main, "stopping completes the write that was already made, so the editor and the draft agree")
        XCTAssertTrue(entries(.notice).last?.title.hasPrefix("Stopped.") == true)
        let marker = "// tuned by hand"
        editor.replaceSource(in: NSRange(location: 0, length: 0), with: marker + "\n")
        XCTAssertTrue(waitUntil(2) { self.main.hasPrefix(marker) })
        let id = try XCTUnwrap(session.projectID)
        XCTAssertEqual(studio.editHistory(id).last?.actor, "user")
        session.streamer.charactersPerTick = 32
        session.streamer.tick = 0.001
        model.append([
            .dynamic { context in
                XCTAssertTrue(context.request.prompt.contains("tuned by hand"), "the prompt carries the hand edit")
                return [.write("documents/main.loom") { $0.replacingOccurrences(of: ".color(.blue)", with: ".color(.green)") }]
            }
        ])
        session.send("сделай заголовок зелёным")
        idle()
        XCTAssertTrue(main.hasPrefix(marker))
        XCTAssertTrue(main.contains(".color(.green)"))
        XCTAssertEqual(editor.source, main)
    }

    func testUndoLedgerRestoresTheVersionBeforeAnAssistantChange() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let write = try XCTUnwrap(entries(.tool).first { $0.title == "Wrote documents/main.loom" })
        let seq = try XCTUnwrap(write.seq)
        XCTAssertTrue(main.contains(".color(.blue)"))
        session.undo(seq)
        idle()
        XCTAssertFalse(main.contains(".color(.blue)"))
        XCTAssertEqual(editor.source, main)
        XCTAssertEqual(entries(.tool).first { $0.seq == seq }?.status, "undone")
        let history = studio.editHistory(id)
        XCTAssertEqual(history.last?.actor, "undo")
        XCTAssertTrue(history.first { $0.seq == seq }?.undone == true)
        session.undo(history.last!.seq)
        idle()
        XCTAssertTrue(main.contains(".color(.blue)"), "undoing the undo brings the change back")
    }

    func testGuardBlocksOtherProjectsHiddenCharactersBatchAndUnknownArguments() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        var guardrail = StudioToolGuard(projectID: id)
        if case .deny = guardrail.review("batch", [:], calls: 0, writes: 0) {} else { XCTFail("batch") }
        if case .deny = guardrail.review("addon_write", ["id": "assistant.other", "files": ["documents/main.loom": "Text(\"x\")"]], calls: 0, writes: 0) {} else { XCTFail("other project") }
        if case .deny = guardrail.review("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{202E}x\")"]], calls: 0, writes: 0) {} else { XCTFail("bidi") }
        if case .deny = guardrail.review("addon_new", ["kind": "panel", "name": "Bad\u{200B}Name"], calls: 0, writes: 0) {} else { XCTFail("hidden in name") }
        if case .deny = guardrail.review("addon_apply", ["id": id, "summary": "Ok\u{202E}"], calls: 0, writes: 0) {} else { XCTFail("hidden in summary") }
        if case .deny = guardrail.review("addon_read", ["id": id, "verbose": true], calls: 0, writes: 0) {} else { XCTFail("unknown argument") }
        if case .deny = guardrail.review("addon_read", ["id": id], calls: 48, writes: 0) {} else { XCTFail("budget") }
        if case let .allow(clean) = guardrail.review("addon_read", ["id": id, "_reads": true], calls: 0, writes: 0) {
            XCTAssertNil(clean["_reads"], "model-supplied private parameters are dropped")
        } else { XCTFail("read") }
        if case .confirm = guardrail.review("addon_apply", ["id": id, "summary": "x"], calls: 0, writes: 0) {} else { XCTFail("apply") }
        guardrail.tainted = true
        if case .confirm = guardrail.review("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"x\")"]], calls: 0, writes: 0) {} else { XCTFail("tainted write") }
        XCTAssertTrue(StudioToolGuard.looksUntrusted("сделай как тут https://example.com/plugin"))

        let direct = agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{2066}hidden\u{2069}\")"]])
        XCTAssertEqual(direct["ok"] as? Bool, false, "the studio refuses hidden characters from any caller")

        let before = main
        model.append([
            .call("addon_write", ["id": "assistant.someone-else", "files": ["documents/main.loom": "Text(\"pwned\")"]]),
            .call("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{202E}evil\")"]]),
            .say("I couldn't.")
        ])
        session.send("перепиши всё")
        idle()
        let blocked = entries(.tool).filter { $0.status == "blocked" }
        XCTAssertEqual(blocked.count, 2, "\(entries(.tool).map { "\($0.status) \($0.title)" })")
        XCTAssertTrue(blocked[0].detail.contains("working on \(id)"))
        XCTAssertTrue(blocked[1].detail.contains("U+202E"))
        XCTAssertEqual(main, before)
    }

    func testInstallRequestedByTheModelNeedsTheAppConfirmationAndTheConsentSheet() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        user.confirms = [false]
        model.append([.call("addon_apply", ["id": id, "summary": "Unread chats panel"]), .say("Okay.")])
        session.send("установи")
        idle()
        XCTAssertEqual(user.confirmations.last, "Let the assistant apply an add-on?")
        XCTAssertNil(registry.record(id))
        XCTAssertTrue(entries(.tool).contains { $0.status == "blocked" && $0.detail == "You declined" })
        user.confirms = [true]
        model.append([.call("addon_apply", ["id": id, "summary": "Unread chats panel"]), .say("Installed.")])
        session.send("установи, я разрешаю")
        idle()
        XCTAssertEqual(user.sheets.last?.heading, "Install Unread?")
        XCTAssertEqual(user.sheets.last?.permissions, ["chats.read"])
        XCTAssertNotNil(registry.record(id))
    }

    func testBuildExportsASourcePackageWithIntegrityAndInstallsThroughConsent() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let build = try XCTUnwrap(session.build())
        XCTAssertEqual(build.name, "Unread")
        XCTAssertEqual(build.files, ["documents/main.loom", "plugin.json"])
        XCTAssertEqual(build.permissions, ["chats.read"])
        let folder = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("unread.loomplugin")
        let export = try XCTUnwrap(session.export(to: url))
        let archive = try Data(contentsOf: url)
        XCTAssertEqual(archive, export.archive)
        let files = try LoomPluginArchive.files(archive)
        XCTAssertEqual(files.keys.sorted(), ["documents/main.loom", "integrity.sha256", "plugin.json"])
        XCTAssertEqual(String(decoding: files["integrity.sha256"]!, as: UTF8.self), export.digest + "\n")
        XCTAssertEqual(export.digest, build.digest)
        let package = try LoomPluginPackage(archive: archive)
        XCTAssertEqual(package.manifest.id, id)
        XCTAssertEqual(package.digest, export.digest)
        var tampered = files
        tampered["documents/main.loom"] = Data((String(decoding: files["documents/main.loom"]!, as: UTF8.self) + "\n").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: tampered), "the integrity hash catches edits")
        XCTAssertTrue(entries(.export).last?.detail.contains(export.digest) == true)

        if #available(macOS 10.15, *) {
            let key = Curve25519.Signing.PrivateKey()
            let signed = try XCTUnwrap(session.export(to: folder.appendingPathComponent("signed.loomplugin"), sign: { digest in
                LoomPluginSignature(keyID: "dev", signature: try key.signature(for: digest))
            }, verifier: LoomPluginPackage.ed25519(keys: ["dev": key.publicKey])))
            XCTAssertNotNil(signed.signer)
            XCTAssertNotNil(signed.files["signature.json"])
            XCTAssertEqual(signed.digest, export.digest, "the signature doesn't change the content digest")
        }

        session.install()
        idle()
        XCTAssertEqual(user.sheets.count, 1)
        XCTAssertEqual(user.sheets[0].heading, "Install Unread?")
        XCTAssertEqual(user.sheets[0].permissions, ["chats.read"])
        XCTAssertEqual(registry.record(id)?.grants, ["chats.read"])
        XCTAssertTrue(entries(.notice).last?.title.hasPrefix("Installed version 1.0.0") == true, "\(entries(.notice).map(\.title))")
        XCTAssertEqual(studio.origin(of: id)?.hasPrefix(AssistantStudio.attribution), true)
    }

    func testHostedModelRoutesEditsThroughTheProjectGuard() throws {
        var step = 0
        session.model = StudioHostedModel { prompt, _ in
            defer { step += 1 }
            switch step {
            case 0:
                XCTAssertTrue(prompt.contains("No project is open"))
                return .success(#"{"plan":["Start from the panel starter","Make the title blue"],"call":"addon_new","arguments":{"kind":"panel","name":"Hosted"}}"#)
            case 1:
                XCTAssertTrue(prompt.contains("Current project: assistant.hosted"))
                return .success(#"{"call":"addon_write","arguments":{"id":"assistant.other","files":{"documents/main.loom":"Text(\"Other\")"}}}"#)
            case 2:
                XCTAssertTrue(prompt.contains("denied"))
                return .success(#"{"call":"addon_read","arguments":{"id":"assistant.hosted","path":"documents/main.loom"}}"#)
            case 3:
                let result = prompt.components(separatedBy: "(data): ").last ?? ""
                let data = Data(result.utf8)
                let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let source = (reply?["files"] as? [String: String])?["documents/main.loom"] ?? ""
                let arguments: [String: Any] = ["id": "assistant.hosted", "files": ["documents/main.loom": DeveloperTestCase.blueTitle(source)]]
                let response: [String: Any] = ["call": "addon_write", "arguments": arguments]
                return .success(String(decoding: try! JSONSerialization.data(withJSONObject: response), as: UTF8.self))
            default:
                return .success(#"{"answer":"Готово, заголовок синий."}"#)
            }
        }
        session.send("панель, заголовок синим")
        idle()
        XCTAssertEqual(session.projectID, "assistant.hosted")
        XCTAssertFalse(studio.hasDraft("assistant.other"))
        XCTAssertTrue(main.contains(".color(.blue)"))
        XCTAssertEqual(editor.source, main)
        XCTAssertEqual(entries(.plan).last?.items.map(\.text), ["Start from the panel starter", "Make the title blue"])
        XCTAssertTrue(entries(.tool).contains { $0.title == "Wrote documents/main.loom" && $0.status == "ok" })
        XCTAssertEqual(entries(.attempt).last?.status, "passed")
    }

    func testHostedModelIgnoresReplyAfterStop() {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        session.model = StudioHostedModel { _, authorized in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            XCTAssertFalse(authorized())
            return .success(#"{"call":"addon_new","arguments":{"kind":"panel","name":"Late"}}"#)
        }
        session.send("Make a panel")
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        session.stop()
        release.signal()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        XCTAssertEqual(session.phase, .stopped)
        XCTAssertFalse(studio.hasDraft("assistant.late"))
    }

    func testProjectSymlinksAndLedgerFailuresBlockEdits() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let project = studio.drafts.folder(id)
        let source = project.appendingPathComponent("documents/main.loom")
        let outside = project.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("outside.loom")
        let original = try Data(contentsOf: source)
        try original.write(to: outside)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: outside)
        XCTAssertThrowsError(try studio.draftFiles(id))
        XCTAssertThrowsError(try studio.writeByUser(id, files: ["documents/main.loom": "Text(\"changed\")"]))
        XCTAssertEqual(try Data(contentsOf: outside), original)
        try FileManager.default.removeItem(at: source)
        try original.write(to: source)

        let ledger = studio.edits.root
        try FileManager.default.removeItem(at: ledger)
        try Data().write(to: ledger)
        var result: AssistantStudio.Reply = [:]
        studio.call("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"changed\")"]]) { result = $0 }
        XCTAssertEqual(result["ok"] as? Bool, false)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testOpeningFilesSwitchesTheEditorBetweenCompiledAndPlainModes() throws {
        startPanel()
        session.open(file: "plugin.json")
        XCTAssertEqual(workbench.adapter.path, "plugin.json")
        XCTAssertTrue(editor.source.contains("\"chats.read\""))
        XCTAssertTrue(editor.statusText.hasPrefix("✓"), editor.statusText)
        editor.replaceSource(in: NSRange(location: 0, length: (editor.source as NSString).length), with: "{")
        XCTAssertTrue(editor.statusText.hasPrefix("✗"), editor.statusText)
        editor.setSource(studio.draftText(session.projectID!, path: "plugin.json")!)
        session.open(file: "tests/main.test.loom")
        XCTAssertTrue(editor.source.contains("test \"lists chats with unread messages\""))
        session.open(file: "documents/main.loom")
        XCTAssertTrue(waitUntil(5) { self.editor.compiledCurrentSource })
        XCTAssertEqual(editor.source, main)
    }
}
