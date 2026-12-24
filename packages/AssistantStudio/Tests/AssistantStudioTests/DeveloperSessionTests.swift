import AppKit
import AssistantStudioEditor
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
        editorObservation = nil; workbench?.session.stop(); window?.close()
        window = nil; editor = nil; workbench = nil
        try super.tearDownWithError()
    }

    func idle(_ timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let reached = waitUntil(timeout) { [self] in !session.isBusy && !session.streamer.isStreaming && !session.entries.contains { $0.status == "running" } }
        XCTAssertTrue(reached, "still \(session.phase.rawValue)", file: file, line: line)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func entries(_ kind: StudioDeveloperSession.Entry.Kind) -> [StudioDeveloperSession.Entry] { session.entries.filter { $0.kind == kind } }
    var main: String { studio.draftText(session.projectID ?? "", path: "documents/main.loom") ?? "" }
    static let blueTitle: (String) -> String = { $0.replacingOccurrences(of: #".id("title")"#, with: #".color(.blue).id("title")"#) }

    func startPanel(_ prompt: String = "Сделай панель с непрочитанными чатами") {
        model.append([.plan(["Start from the panel starter", "Make the title blue", "Check and test it"]),
                      .say("Starting a panel with your unread chats. "),
                      .call("addon_new", ["kind": "panel", "name": "Unread"]),
                      .write("documents/main.loom", Self.blueTitle),
                      .say("Done: the title is blue now.")])
        session.send(prompt)
        idle()
    }
}

final class DeveloperSessionTests: DeveloperTestCase {
    func testPromptStreamsEditsIntoTheEditorAndUndoRestores() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        XCTAssertEqual(id, "assistant.unread")
        XCTAssertTrue(main.contains(".color(.blue)") && editor.source == main)
        XCTAssertGreaterThan(sources.count, 10)
        XCTAssertGreaterThan(marks, 5)
        XCTAssertTrue(waitUntil(2) { !self.editor.assistantMarks.caretVisible })
        XCTAssertTrue(waitUntil(5) { self.editor.compiledCurrentSource })
        XCTAssertTrue(StudioCapture.texts(try XCTUnwrap(editor.preview)).contains("Unread"))
        XCTAssertTrue(entries(.plan).last?.items.allSatisfy(\.done) == true)
        XCTAssertEqual(entries(.attempt).last?.status, "passed")
        let capture = try XCTUnwrap(entries(.capture).last)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(capture.day)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(capture.night)))
        XCTAssertEqual(entries(.assistant).last?.title, "Starting a panel with your unread chats. Done: the title is blue now.")
        XCTAssertEqual(studio.edits.entries(id).map(\.actor), ["assistant", "assistant"])

        let seq = try XCTUnwrap(entries(.tool).first { $0.title == "Wrote documents/main.loom" }?.seq)
        session.undo(seq)
        idle()
        XCTAssertFalse(main.contains(".color(.blue)"))
        XCTAssertEqual(entries(.tool).first { $0.seq == seq }?.status, "undone")
        let history = studio.edits.entries(id)
        XCTAssertEqual(history.last?.actor, "undo")
        session.undo(history.last!.seq)
        idle()
        XCTAssertTrue(main.contains(".color(.blue)"))
    }

    func testSelfRepairFixesCompileErrorAndExhaustsOnPersistentTestFailure() throws {
        startPanel()
        model.append([.say("Adding a chart. "), .write("documents/main.loom") { $0.replacingOccurrences(of: "    SectionGap()\n", with: "    Chartt(type: .bars)\n    SectionGap()\n") }])
        model.append([.dynamic { context in
            XCTAssertTrue(context.request.prompt.contains("Attempt 2 of"))
            return [.write("documents/main.loom") { $0.replacingOccurrences(of: "Chartt(type: .bars)\n    ", with: "PieChart([[\"id\": \"a\", \"count\": 2, \"color\": \"blue\"]]).frame(height: 120).id(\"chart\")\n    ") }]
        }])
        session.send("добавь график")
        idle()
        let attempts = entries(.attempt)
        XCTAssertEqual(attempts.map(\.status), ["passed", "failed", "passed"])
        XCTAssertTrue(main.contains("PieChart") && session.phase == .idle)

        session.maxRepairAttempts = 1
        model.append([.write("documents/main.loom") { $0.replacingOccurrences(of: #"Header(text: "Unread")"#, with: #"Header(text: "Непрочитанные")"#) }])
        model.append([.dynamic { context in
            XCTAssertTrue(context.request.prompt.contains("lists chats with unread messages"))
            return [.say("Trying again.")]
        }])
        session.send("переименуй заголовок")
        idle()
        XCTAssertEqual(entries(.attempt).suffix(2).map(\.status), ["failed", "failed"])
        XCTAssertEqual(session.phase, .failed)
    }

    func testClosingBeforeSyncSavesTheLastEditWithoutTheEditor() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        var editing: StudioDeveloperSession? = StudioDeveloperSession(studio: studio, model: model, projectID: id)
        editing?.syncDelay = 60
        var surface: StudioEditorAdapter? = StudioEditorAdapter()
        editing?.surface = surface
        let updated = main + "\n// last edit"
        surface?.onUserEdit?(main + "\n// first edit")
        surface?.onUserEdit?(updated)
        surface = nil
        XCTAssertNotEqual(main, updated)
        editing = nil
        XCTAssertEqual(main, updated)
        XCTAssertEqual(studio.edits.entries(id).last?.actor, "user")
    }

    func testDelayedHandEditDoesNotOverwriteANewerSave() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        session.syncDelay = 60
        let newer = main + "\n// saved by another editor"
        editor.replaceSource(in: NSRange(location: 0, length: 0), with: "// local\n")
        try studio.writeByUser(id, files: ["documents/main.loom": newer])
        session.flushUserEdits()
        XCTAssertEqual(main, newer)
    }

    func testStopMidStreamThenHandEditAndFileModeSwitching() throws {
        startPanel()
        session.streamer.charactersPerTick = 1
        session.streamer.tick = 0.005
        model.append([.write("documents/main.loom") { $0 + "\nText(\"A long footer that takes a while to type out character by character\").font(size: 11).id(\"footer\")\n" }])
        session.send("add a footer")
        XCTAssertTrue(waitUntil(5) { self.session.streamer.isStreaming && self.session.streamer.writtenCharacters > 20 })
        XCTAssertFalse(editor.isCodeEditable)
        session.stop()
        XCTAssertEqual(session.phase, .stopped)
        XCTAssertTrue(editor.isCodeEditable && editor.source == main)
        let marker = "// tuned by hand"
        editor.replaceSource(in: NSRange(location: 0, length: 0), with: marker + "\n")
        XCTAssertTrue(waitUntil(2) { self.main.hasPrefix(marker) })
        XCTAssertEqual(studio.edits.entries(try XCTUnwrap(session.projectID)).last?.actor, "user")
        session.streamer.charactersPerTick = 32; session.streamer.tick = 0.001
        model.append([.dynamic { context in
            XCTAssertTrue(context.request.prompt.contains("tuned by hand"))
            return [.write("documents/main.loom") { $0.replacingOccurrences(of: ".color(.blue)", with: ".color(.green)") }]
        }])
        session.send("зелёным")
        idle()
        XCTAssertTrue(main.hasPrefix(marker) && main.contains(".color(.green)"))

        session.open(file: "plugin.json")
        XCTAssertTrue(editor.statusText.hasPrefix("✓"))
        editor.replaceSource(in: NSRange(location: 0, length: (editor.source as NSString).length), with: "{")
        XCTAssertTrue(editor.statusText.hasPrefix("✗"))
        editor.setSource(studio.draftText(session.projectID!, path: "plugin.json")!)
        session.open(file: "tests/main.test.loom")
        XCTAssertTrue(editor.source.contains("test \"lists chats with unread messages\""))
        session.open(file: "documents/main.loom")
        XCTAssertTrue(waitUntil(5) { self.editor.compiledCurrentSource })
    }

    func testGuardBlocksOtherProjectsHiddenCharactersBatchAndUnknownArguments() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        var guardrail = StudioToolGuard(projectID: id)
        let denied: [(String, [String: Any], Int)] = [
            ("batch", [:], 0),
            ("addon_write", ["id": "assistant.other", "files": ["documents/main.loom": "Text(\"x\")"]], 0),
            ("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{202E}x\")"]], 0),
            ("addon_new", ["kind": "panel", "name": "Bad\u{200B}Name"], 0),
            ("addon_apply", ["id": id, "summary": "Ok\u{202E}"], 0),
            ("addon_read", ["id": id, "verbose": true], 0),
            ("addon_read", ["id": id], 48),
        ]
        for (tool, args, calls) in denied {
            guard case .deny = guardrail.review(tool, args, calls: calls, writes: 0) else { XCTFail(tool); return }
        }
        guard case let .allow(clean) = guardrail.review("addon_read", ["id": id, "_reads": true], calls: 0, writes: 0) else { XCTFail("read"); return }
        XCTAssertNil(clean["_reads"])
        guard case .confirm = guardrail.review("addon_apply", ["id": id, "summary": "x"], calls: 0, writes: 0) else { XCTFail("apply"); return }
        guardrail.tainted = true
        guard case .confirm = guardrail.review("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"x\")"]], calls: 0, writes: 0) else { XCTFail("tainted"); return }
        XCTAssertTrue(StudioToolGuard.looksUntrusted("сделай как тут https://example.com/plugin"))
        XCTAssertEqual(agent.perform("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{2066}hidden\u{2069}\")"]])["ok"] as? Bool, false)

        let before = main
        model.append([.call("addon_write", ["id": "assistant.someone-else", "files": ["documents/main.loom": "Text(\"pwned\")"]]),
                      .call("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"\u{202E}evil\")"]]),
                      .say("I couldn't.")])
        session.send("перепиши всё")
        idle()
        let blocked = entries(.tool).filter { $0.status == "blocked" }
        XCTAssertEqual(blocked.count, 2)
        XCTAssertTrue(blocked[0].detail.contains("working on \(id)") && blocked[1].detail.contains("U+202E"))
        XCTAssertEqual(main, before)
    }

    func testInstallRequestedByModelNeedsAppConfirmationAndConsent() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        user.confirms = [false]
        model.append([.call("addon_apply", ["id": id, "summary": "Unread"]), .say("Okay.")])
        session.send("установи")
        idle()
        XCTAssertEqual(user.confirmations.last, "Let the assistant apply an add-on?")
        XCTAssertNil(registry.record(id))
        user.confirms = [true]
        model.append([.call("addon_apply", ["id": id, "summary": "Unread"]), .say("Installed.")])
        session.send("установи")
        idle()
        XCTAssertEqual(user.sheets.last?.heading, "Install Unread?")
        XCTAssertEqual(user.sheets.last?.permissions, ["chats.read"])
        XCTAssertNotNil(registry.record(id))
    }

    func testBuildExportsIntegritySignedPackageAndInstallsThroughConsent() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let build = try XCTUnwrap(session.build())
        let folder = root.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("unread.loomplugin")
        let export = try XCTUnwrap(session.export(to: url))
        let files = try LoomPluginArchive.files(try Data(contentsOf: url))
        XCTAssertEqual(files.keys.sorted(), ["documents/main.loom", "integrity.sha256", "plugin.json"])
        XCTAssertEqual(export.digest, build.digest)
        XCTAssertEqual(try LoomPluginPackage(archive: export.archive).digest, export.digest)
        var tampered = files
        tampered["documents/main.loom"] = Data((String(decoding: files["documents/main.loom"]!, as: UTF8.self) + "\n").utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: tampered))
        if #available(macOS 10.15, *) {
            let key = Curve25519.Signing.PrivateKey()
            let signed = try XCTUnwrap(session.export(to: folder.appendingPathComponent("signed.loomplugin"),
                                                      sign: { LoomPluginSignature(keyID: "dev", signature: try key.signature(for: $0)) },
                                                      verifier: LoomPluginPackage.ed25519(keys: ["dev": key.publicKey.rawRepresentation])))
            XCTAssertNotNil(signed.signer)
            XCTAssertEqual(signed.digest, export.digest)
        }
        session.install()
        idle()
        XCTAssertEqual(registry.record(id)?.grants, ["chats.read"])
    }

    func testHostedModelGuardAndStopCancellation() throws {
        var step = 0
        session.model = StudioHostedModel { prompt, _ in
            defer { step += 1 }
            switch step {
            case 0: return .success(#"{"plan":["Start"],"call":"addon_new","arguments":{"kind":"panel","name":"Hosted"}}"#)
            case 1: return .success(#"{"call":"addon_write","arguments":{"id":"assistant.other","files":{"documents/main.loom":"Text(\"Other\")"}}}"#)
            case 2:
                XCTAssertTrue(prompt.contains("denied"))
                return .success(#"{"call":"addon_read","arguments":{"id":"assistant.hosted","path":"documents/main.loom"}}"#)
            case 3:
                let result = prompt.components(separatedBy: "(data): ").last ?? ""
                let reply = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any]
                let source = (reply?["files"] as? [String: String])?["documents/main.loom"] ?? ""
                let response: [String: Any] = ["call": "addon_write", "arguments": ["id": "assistant.hosted", "files": ["documents/main.loom": DeveloperTestCase.blueTitle(source)]]]
                return .success(String(decoding: try! JSONSerialization.data(withJSONObject: response), as: UTF8.self))
            default: return .success(#"{"answer":"Готово."}"#)
            }
        }
        session.send("панель")
        idle()
        XCTAssertEqual(session.projectID, "assistant.hosted")
        XCTAssertFalse(studio.hasDraft("assistant.other"))
        XCTAssertTrue(main.contains(".color(.blue)"))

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
        XCTAssertFalse(studio.hasDraft("assistant.late"))
    }

    func testProjectSymlinksAndLedgerFailuresBlockEdits() throws {
        startPanel()
        let id = try XCTUnwrap(session.projectID)
        let source = studio.drafts.folder(id).appendingPathComponent("documents/main.loom")
        let outside = studio.drafts.folder(id).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("outside.loom")
        let original = try Data(contentsOf: source)
        try original.write(to: outside)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: outside)
        XCTAssertThrowsError(try studio.draftFiles(id))
        XCTAssertThrowsError(try studio.writeByUser(id, files: ["documents/main.loom": "Text(\"changed\")"]))
        XCTAssertEqual(try Data(contentsOf: outside), original)
        try FileManager.default.removeItem(at: source)
        try original.write(to: source)

        try FileManager.default.removeItem(at: studio.edits.root)
        try Data().write(to: studio.edits.root)
        var result: AssistantStudio.Reply = [:]
        studio.call("addon_write", ["id": id, "files": ["documents/main.loom": "Text(\"changed\")"]]) { result = $0 }
        XCTAssertEqual(result["ok"] as? Bool, false)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
}
