import Foundation
import LoomCore
import LoomTelegramAPI
import XCTest
@testable import StudioCore

final class StudioEditingTests: XCTestCase {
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
        XCTAssertEqual(try ledger.record(id, actor: "user", summary: "typed", before: text("b"), after: text("c"))?.seq, 2)
        XCTAssertThrowsError(try ledger.record(id, actor: "user", summary: "fails", before: text("c"), after: text("d")) { throw StudioError("disk") })
        XCTAssertEqual(ledger.entries(id).map(\.summary), ["first", "typed"])
        XCTAssertEqual(ledger.before(id, seq: 2), text("b"))
        XCTAssertNil(ledger.before(id, seq: 3))
        let reopened = StudioEditLedger(root: root, metadata: metadata, prepared: try StudioEditLedger.prepare(root: root, metadata: metadata))
        XCTAssertEqual(reopened.entries(id).map(\.seq), [1, 2])
        XCTAssertEqual(try reopened.record(id, actor: "user", summary: "back", before: text("c"), after: text("b"))?.seq, 3)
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
        XCTAssertThrowsError(try StudioToolGuard.checkParameters(["a.loom": "x\ny\u{202E}"])) { XCTAssertEqual("\($0)", "arguments.a.loom:2 contains the invisible character U+202E; write visible text only") }
        XCTAssertThrowsError(try StudioToolGuard.checkParameters(["a.loom": "\u{7}"])) { XCTAssertEqual("\($0)", "arguments.a.loom:1 contains the control character U+0007") }
        XCTAssertNoThrow(try StudioToolGuard.checkParameters(["a.loom": "Привет\t😀\r\n", "b.loom": NSNull()]))
    }

    func testTheManifestFormEditsPermissionsAndEntries() {
        var form = StudioManifestForm(object: ["name": "X", "extensions": [["id": "menu"], ["id": "panel"]]])
        form.toggle(permission: "network:api.example.com")
        form.setReason(" Weather ", for: "network:api.example.com")
        form.toggleRequired("network:api.example.com")
        XCTAssertEqual(form.permissions.map(\.reason), ["Weather"])
        XCTAssertEqual(form.permissions.map(\.required), [true])
        form.toggle(permission: "network:api.example.com")
        XCTAssertTrue(form.permissions.isEmpty)
        form.removeEntry("menu")
        XCTAssertEqual(form.entries.compactMap { $0["id"] as? String }, ["panel"])
    }

    func testPreviewEventsNameTheChatAndTheMessage() {
        for kind in [TelegramEventKind.newMessage, .edit, .reaction, .chatListChange] {
            let event = StudioFixtureBackend.event(kind, chat: StudioFixtureBackend.workChat, message: StudioFixtureBackend.fixtureMessage)
            XCTAssertEqual(event.peerId?.string, kind == .chatListChange ? nil : StudioFixtureBackend.workChat)
            XCTAssertEqual(event.messageId?.string, kind == .chatListChange ? nil : StudioFixtureBackend.fixtureMessage)
        }
    }
}
