import Foundation
import LoomCore
import LoomTelegramAPI
import XCTest
@testable import StudioCore

final class StudioEditingTests: XCTestCase {
    private final class Surface: StudioEditorSurface {
        var path: String?
        var text = ""
        var onUserEdit: ((String) -> Void)?
        var editable = true
        func show(path: String, text: String) { self.path = path; self.text = text }
        func replace(_ range: NSRange, with replacement: String) { text = (text as NSString).replacingCharacters(in: range, with: replacement) }
        func mark(inserted: NSRange?, removed: NSRange?, caret: Int?) {}
        func clearMarks() {}
        func setEditable(_ editable: Bool) { self.editable = editable }
    }

    private final class CompilingSurface: StudioEditorSurface {
        var path: String?
        var text = ""
        var problems = ["documents/main.loom:2:5: Unknown view"]
        var onUserEdit: ((String) -> Void)?
        func show(path: String, text: String) {}
        func replace(_ range: NSRange, with text: String) {}
        func mark(inserted: NSRange?, removed: NSRange?, caret: Int?) {}
        func clearMarks() {}
        func setEditable(_ editable: Bool) {}
    }

    private final class Sink: StudioModelSink {
        var plans: [[String]] = []
        var calls: [String] = []
        var result: Result<String, Error>?
        var finished: () -> Void = {}
        func modelPlan(_ steps: [String]) { plans.append(steps) }
        func modelCall(_ name: String, _ arguments: [String: Any], reply: @escaping ([String: Any]) -> Void) {
            calls.append(name)
            reply(["ok": true, "id": "assistant.hosted"])
        }
        func modelFinished(_ result: Result<String, Error>) { self.result = result; finished() }
    }

    private var root: URL!
    private let id = "assistant.draft"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-core-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func text(_ value: String) -> [String: Data] { ["documents/main.loom": Data(value.utf8)] }

    func testLineDiffProducesMinimalHunks() {
        XCTAssertEqual(StudioDiff.hunks("a\nb\nc\nd\n", "a\nB\nc\nd\ne\n"),
                       [StudioHunk(oldStart: 1, oldCount: 1, newLines: ["B\n"]), StudioHunk(oldStart: 4, oldCount: 0, newLines: ["e\n"])])
        XCTAssertEqual(StudioDiff.hunks("", "x"), [StudioHunk(oldStart: 0, oldCount: 0, newLines: ["x"])])
        XCTAssertTrue(StudioDiff.hunks("same", "same").isEmpty)
    }

    func testTheStreamerTypesTheNewTextIntoTheEditor() {
        let old = "a\nold\nz\n", new = "a\nнов😀ый\nmore\nz\n"
        for size in [0, 1, 3, 100] {
            let surface = Surface(), streamer = StudioEditStreamer()
            streamer.surface = surface
            streamer.charactersPerTick = size
            streamer.tick = 0.001
            streamer.removalPause = 0.001
            let done = expectation(description: "typed by \(size)")
            streamer.enqueue(path: "documents/main.loom", from: old, text: new) { done.fulfill() }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(surface.text, new)
            XCTAssertTrue(surface.editable)
            XCTAssertFalse(streamer.isStreaming)
        }
    }

    func testDraftsAreReplacedAsAWholeAndRefuseLinks() throws {
        let drafts = DraftStore(root: root)
        try drafts.replace(id, files: text("one"))
        try drafts.replace(id, files: ["documents/other.loom": Data("two".utf8)])
        XCTAssertEqual(try drafts.files(id), ["documents/other.loom": Data("two".utf8)])
        XCTAssertEqual(drafts.ids(), [id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [id])
        XCTAssertThrowsError(try drafts.replace("other.draft", files: text("x")))
        XCTAssertThrowsError(try drafts.updated(id, files: [:], changes: ["../x.loom": Data()]))
        XCTAssertEqual(try drafts.updated(id, files: text("x"), changes: ["documents/main.loom": Data?.none, "plugin.json": Data()]), ["plugin.json": Data()])
        try FileManager.default.createSymbolicLink(at: drafts.folder(id).appendingPathComponent("documents/main.loom"), withDestinationURL: root)
        XCTAssertThrowsError(try drafts.files(id))
        try drafts.remove(id)
        XCTAssertFalse(drafts.exists(id))
        try FileManager.default.createSymbolicLink(at: drafts.folder(id), withDestinationURL: FileManager.default.temporaryDirectory)
        XCTAssertThrowsError(try drafts.files(id))
        XCTAssertThrowsError(try drafts.replace(id, files: text("x")))
    }

    func testTheEditHistorySurvivesAReopenAndAFailedWrite() throws {
        let metadata = FixtureMetadata()
        let ledger = StudioEditLedger(root: root, metadata: metadata)
        XCTAssertNil(try ledger.record(id, actor: "user", summary: "same", before: text("a"), after: text("a")))
        XCTAssertEqual(try ledger.record(id, actor: "assistant", summary: "first", before: text("a"), after: text("b"))?.seq, 1)
        XCTAssertEqual(try ledger.record(id, actor: "user", summary: "typed", before: text("b"), after: text("c"), coalesce: true)?.seq, 2)
        XCTAssertEqual(try ledger.record(id, actor: "user", summary: "typed more", before: text("c"), after: text("d"), coalesce: true)?.seq, 2)
        XCTAssertThrowsError(try ledger.record(id, actor: "user", summary: "fails", before: text("d"), after: text("e")) { throw StudioError("disk") })
        XCTAssertEqual(ledger.entries(id).map(\.summary), ["first", "typed more"])
        XCTAssertEqual(ledger.before(id, seq: 2), text("b"))
        XCTAssertNil(ledger.before(id, seq: 3))
        let reopened = StudioEditLedger(root: root, metadata: metadata, prepared: try StudioEditLedger.prepare(root: root, metadata: metadata))
        XCTAssertEqual(reopened.entries(id).map(\.seq), [1, 2])
        XCTAssertEqual(try reopened.record(id, actor: "undo", summary: "back", before: text("d"), after: text("b"), undoFrom: 2)?.seq, 3)
        XCTAssertEqual(reopened.entries(id).map(\.undone), [false, true, false])
        metadata.isPending = true
        XCTAssertThrowsError(try StudioEditLedger.prepare(root: root, metadata: metadata)) { XCTAssertNotNil(metadata.pendingInputs($0)) }
    }

    func testJSONKeepsBooleansApartFromNumbers() throws {
        let source = #"{"yes":true,"no":false,"one":1,"zero":0,"half":0.5,"none":null,"list":[1,true]}"#
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any])
        let expected: Value = .record(LoomRecord(["yes": .bool(true), "no": .bool(false), "one": .int(1), "zero": .int(0), "half": .double(0.5), "none": .null, "list": .list([.int(1), .bool(true)])]))
        XCTAssertEqual(StudioJSON.value(object), expected)
        XCTAssertEqual(StudioJSON.value(["yes": true, "no": false, "one": 1, "zero": 0, "half": 0.5, "none": NSNull(), "list": [1, true] as [Any]] as [String: Any]), expected)
        XCTAssertEqual(StudioJSON.value(try XCTUnwrap(StudioJSON.object(StudioJSON.data(object)))), expected)
    }

    func testTheToolGuardNamesTheHiddenCharacterAndItsLine() {
        XCTAssertThrowsError(try StudioToolGuard.checkText(["a.loom": "x\ny\u{202E}"])) { XCTAssertEqual("\($0)", "a.loom:2 contains the invisible character U+202E; write visible text only") }
        XCTAssertThrowsError(try StudioToolGuard.checkText(["a.loom": "\u{7}"])) { XCTAssertEqual("\($0)", "a.loom:1 contains the control character U+0007") }
        XCTAssertNoThrow(try StudioToolGuard.checkText(["a.loom": "Привет\t😀\r\n", "b.loom": nil]))
        var review = StudioToolGuard(projectID: id)
        guard case let .allow(clean) = review.review("addon_read", ["id": id, "_reads": true], calls: 0, writes: 0) else { return XCTFail("read") }
        XCTAssertNil(clean["_reads"])
        for (tool, params, calls) in [("batch", [:], 0), ("addon_read", ["id": "assistant.other"], 0), ("addon_read", ["id": id, "verbose": true], 0), ("addon_read", ["id": id], 48), ("shell", [:], 0)] as [(String, [String: Any], Int)] {
            guard case .deny = review.review(tool, params, calls: calls, writes: 0) else { return XCTFail(tool) }
        }
        guard case .confirm = review.review("addon_apply", ["id": id, "summary": "x"], calls: 0, writes: 0) else { return XCTFail("apply") }
        review.tainted = true
        guard case .confirm = review.review("addon_write", ["id": id, "files": ["documents/main.loom": "Text(1)"]], calls: 0, writes: 0) else { return XCTFail("write") }
    }

    func testTheManifestFormEditsPermissionsAndEntries() {
        var form = StudioManifestForm(object: ["name": "X", "extensions": [["id": "menu"], ["id": "panel"]]])
        XCTAssertNil(form.addNetworkHost("  "))
        XCTAssertEqual(form.addNetworkHost(" API.Example.com "), "network:api.example.com")
        form.setReason(" Weather ", for: "network:api.example.com")
        form.toggleRequired("network:api.example.com")
        XCTAssertEqual(form.permissions.map(\.reason), ["Weather"])
        XCTAssertEqual(form.permissions.map(\.required), [true])
        form.toggle(permission: "network:api.example.com")
        XCTAssertTrue(form.permissions.isEmpty)
        form.removeEntry("menu")
        XCTAssertEqual(form.entries.compactMap { $0["id"] as? String }, ["panel"])
    }

    func testTheHostedModelRunsAllowedToolsOnly() {
        var replies = [#"{"plan":["Start"],"call":"addon_new","arguments":{}}"#, #"{"answer":"Done"}"#]
        var prompts: [String] = []
        let model = StudioHostedModel { prompt, _ in
            prompts.append(prompt)
            return .success(replies.removeFirst())
        }
        let sink = Sink()
        let request = StudioModelRequest(prompt: "Make it", projectID: nil, history: [])
        let done = expectation(description: "answer")
        sink.finished = { done.fulfill() }
        let turn = model.start(request, sink: sink)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try sink.result?.get(), "Done")
        XCTAssertEqual(sink.calls, ["addon_new"])
        XCTAssertEqual(prompts.map { $0.contains("Current project: assistant.hosted") }, [false, true])
        replies = [#"{"call":"addon_apply","arguments":{}}"#]
        let refused = expectation(description: "refused")
        sink.finished = { refused.fulfill() }
        let second = model.start(request, sink: sink)
        wait(for: [refused], timeout: 5)
        XCTAssertThrowsError(try sink.result?.get())
        XCTAssertEqual(sink.calls, ["addon_new"])
        turn.cancel()
        second.cancel()
    }

    func testAnEditorSurfaceReportsItsProblemsAndOthersHaveNone() {
        let surfaces: [StudioEditorSurface] = [Surface(), CompilingSurface()]
        XCTAssertEqual(surfaces.map { $0.problems }, [[], ["documents/main.loom:2:5: Unknown view"]])
    }

    func testPreviewEventsNameTheChatAndTheMessage() {
        for kind in [TelegramEventKind.newMessage, .edit, .reaction, .chatListChange] {
            let event = StudioFixtureBackend.event(kind, chat: StudioFixtureBackend.workChat, message: StudioFixtureBackend.fixtureMessage)
            XCTAssertEqual(event.peerId?.string, kind == .chatListChange ? nil : StudioFixtureBackend.workChat)
            XCTAssertEqual(event.messageId?.string, kind == .chatListChange ? nil : StudioFixtureBackend.fixtureMessage)
        }
    }
}
