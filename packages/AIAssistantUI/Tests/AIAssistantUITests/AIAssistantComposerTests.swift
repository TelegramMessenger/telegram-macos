import Foundation
import LocalAgent
import TelegramCore
import XCTest
@testable import AIAssistantUI

final class AIAssistantComposerTests: XCTestCase {
    private var root: URL!
    private var wasLocked = true

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        wasLocked = AIAssistantEncryptedStorage.isLocked
        AIAssistantEncryptedStorage.configure(rootDirectory: root, key: Data(repeating: 42, count: 32), legacyPreferences: nil)
        AIAssistantEncryptedStorage.setLocked(false)
    }

    override func tearDownWithError() throws {
        AIAssistantEncryptedStorage.setLocked(wasLocked)
        AIAssistantEncryptedStorage.removeItem(at: root)
    }

    private func history(_ chat: String = "one") -> AIAssistantHistory {
        AIAssistantHistory(directory: root.appendingPathComponent(chat))
    }

    private func draft(_ chat: String) -> AIAssistantComposerDraft {
        AIAssistantComposerDraft(directory: root.appendingPathComponent(chat), persistent: true)
    }

    @discardableResult
    private func send(_ text: String, _ queue: AIAssistantOutbox, reply: Int32? = nil) throws -> AIAssistantRecord {
        try XCTUnwrap(queue.enqueue([(text, nil)], typed: text, plan: false, replyTo: reply, quote: nil).first)
    }

    func testSendDuringCompactionUsesFinishedSummary() throws {
        let history = history()
        let queue = AIAssistantOutbox(history: history)
        let summary = history.append(outgoing: false, text: "", kind: .summary)
        try send("Follow up", queue)
        XCTAssertEqual(history.records.last?.outgoing, true)
        XCTAssertNotNil(history.records.last?.delivery)
        XCTAssertTrue(queue.begin(online: true, compacting: true, pending: 0).isEmpty)
        XCTAssertTrue(history.turns().isEmpty)
        history.update(id: summary.id) { $0.text = "Earlier conversation" }
        let sent = try XCTUnwrap(queue.begin(online: true, compacting: false, pending: 0).first)
        XCTAssertEqual(sent.text, "Follow up")
        XCTAssertEqual(history.turns(before: sent.id).map(\.text), ["Earlier conversation"])
        queue.finish(try XCTUnwrap(sent.delivery?.token))
        XCTAssertEqual(history.turns().map(\.text), ["Earlier conversation", "Follow up"])
    }

    func testPendingTurnKeepsFIFOAcrossEditingRemovalAndRelaunch() throws {
        let original = history()
        let queue = AIAssistantOutbox(history: original)
        let first = try send("First", queue)
        let second = try send("Second", queue, reply: first.id)
        let removed = try send("Remove me", queue)
        try send("Fourth", queue)
        XCTAssertTrue(queue.begin(online: true, compacting: false, pending: 1).isEmpty)
        XCTAssertTrue(queue.edit(second.id, text: "Edited second"))
        original.remove(ids: queue.removable([removed.id]))
        original.flush()
        XCTAssertEqual(AIAssistantHistory.probe(directory: original.directory)?.attention, true)

        let restored = history()
        let next = AIAssistantOutbox(history: restored)
        XCTAssertTrue(next.begin(online: false, compacting: false, pending: 0).isEmpty)
        var lastSent: Int32?
        for text in ["First", "Edited second", "Fourth"] {
            let sent = try XCTUnwrap(next.begin(online: true, compacting: false, pending: 0).first)
            XCTAssertEqual(sent.text, text)
            if text == "Edited second" {
                XCTAssertEqual(sent.replyTo, lastSent)
                XCTAssertEqual(sent.delivery?.typed, text)
            }
            XCTAssertTrue(next.begin(online: true, compacting: false, pending: 0).isEmpty)
            next.finish(try XCTUnwrap(sent.delivery?.token))
            XCTAssertTrue(next.begin(online: true, compacting: false, pending: 1).isEmpty)
            lastSent = sent.id
        }
        XCTAssertNil(AIAssistantOutbox(history: history()).first)
        XCTAssertEqual(restored.turns().map(\.text), ["First", "Edited second", "Fourth"])
    }

    func testInterruptedHandoffKeepsItsClientTurnAndPosition() throws {
        let original = history()
        let queue = AIAssistantOutbox(history: original)
        let first = try send("In flight", queue)
        try send("Waiting", queue)
        _ = queue.begin(online: true, compacting: false, pending: 0)
        let restored = AIAssistantOutbox(history: history())
        XCTAssertEqual(restored.first?.token, first.delivery?.token)
        XCTAssertEqual(restored.first?.attempted, true)
        restored.finish(try XCTUnwrap(restored.first?.token))
        XCTAssertEqual(restored.begin(online: true, compacting: false, pending: 0).first?.text, "Waiting")
    }

    func testNativeOffersFollowTheirPredecessorAndPersistAnUnacknowledgedEdit() throws {
        let history = history()
        let queue = AIAssistantOutbox(history: history)
        let first = try send("First", queue)
        let second = try send("Second", queue)
        XCTAssertEqual(queue.nextNativeOffer(after: "running")?.record.id, first.id)
        history.update(id: first.id) {
            $0.delivery?.native = .init(after: "running")
            $0.delivery?.native?.turn = "one"
        }
        XCTAssertEqual(queue.nextNativeOffer(after: "running")?.after, "one")
        XCTAssertEqual(queue.nextNativeOffer(after: "running")?.record.id, second.id)
        history.update(id: second.id) {
            $0.delivery?.native = .init(after: "one")
            $0.delivery?.native?.turn = "two"
        }
        XCTAssertNil(queue.nextNativeOffer(after: "running"))
        XCTAssertTrue(queue.edit(second.id, text: "Corrected"))
        let reopened = self.history()
        let resumed = AIAssistantOutbox(history: reopened)
        let change = try XCTUnwrap(reopened.records.last?.delivery?.native?.change)
        XCTAssertEqual(change.text, "Corrected")
        resumed.resolveChange(second.id, change: change, applied: true)
        XCTAssertEqual(reopened.records.last?.text, "Corrected")
        XCTAssertTrue(resumed.removable([second.id]).isEmpty)
        let removal = try XCTUnwrap(reopened.records.last?.delivery?.native?.change)
        XCTAssertNil(removal.text)
        resumed.resolveChange(second.id, change: removal, applied: true)
        XCTAssertEqual(self.history().records.map(\.text), ["First"])
    }

    func testNativeOffersCannotPassAnEarlierLocalOnlyMessage() throws {
        let history = history()
        let queue = AIAssistantOutbox(history: history)
        _ = try send("/plan write a plan", queue)
        _ = try send("Wait for the plan", queue)
        XCTAssertNil(queue.nextNativeOffer(after: "running"))
    }

    func testDraftSwitchRestoresSelectionAndAttachmentsAndSendingClearsOneChat() throws {
        let first = draft("one")
        let firstHistory = history()
        first.update(input: .init(inputText: "A🐈B", selectionRange: 1..<3, attributes: []), pastes: [:])
        let input = first.state.input
        let bytes = Data("hello".utf8)
        let stored = try XCTUnwrap(firstHistory.storeAttachment(bytes, name: "note.txt"))
        let file = AIAssistantRecord.ComposerFile(name: "note.txt", size: Int64(bytes.count), isImage: false, duration: nil, stored: stored, media: nil)
        first.setFiles([file])
        let second = draft("two")
        second.update(input: .init(inputText: "Other agent", selectionRange: 3..<3, attributes: []), pastes: [:])
        let secondInput = second.state.input
        second.flush()
        let restored = draft("one")
        XCTAssertEqual(restored.state.input, input)
        XCTAssertEqual(restored.state.files, [file])
        XCTAssertEqual(AIAssistantHistory.probe(directory: firstHistory.directory)?.blank, false)
        let queue = AIAssistantOutbox(history: firstHistory)
        XCTAssertFalse(restored.submit { _ in false })
        XCTAssertEqual(restored.state.input, input)
        XCTAssertTrue(restored.submit { revision in
            !queue.enqueue([(restored.state.input.inputText, file)], typed: input.inputText, plan: false, replyTo: nil, quote: nil, composerRevision: revision).isEmpty
        })
        XCTAssertTrue(draft("one").state.isEmpty)
        XCTAssertEqual(draft("two").state.input, secondInput)
        let submitted = try XCTUnwrap(history().records.first)
        XCTAssertEqual(submitted.delivery?.file, file)
        let url = firstHistory.attachmentURL(.init(fileName: stored, name: file.name, mimeType: "text/plain", size: file.size))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testRichDraftAndItsFilesStayWithTheirAgentUntilAccepted() throws {
        let content = Data("formatted document".utf8)
        let bytes = Data("illustration".utf8)
        let first = draft("one")
        let history = history()
        let stored = try XCTUnwrap(history.storeAttachment(bytes, name: "illustration.png"))
        let file = AIAssistantRecord.ComposerFile(name: "illustration.png", size: Int64(bytes.count), isImage: true, duration: nil, stored: stored, media: nil)
        first.setDocument(content, files: [file])
        let restored = draft("one")
        XCTAssertEqual(restored.state.document, content)
        XCTAssertEqual(restored.state.documentFiles, [file])
        XCTAssertTrue(draft("two").state.isEmpty)
        XCTAssertFalse(restored.state.isEmpty)
        let queue = AIAssistantOutbox(history: history)
        XCTAssertTrue(restored.submit { revision in
            !queue.enqueue([("Formatted caption", file)], typed: nil, plan: false, replyTo: nil, quote: nil, composerRevision: revision).isEmpty
        })
        XCTAssertTrue(draft("one").state.isEmpty)
        XCTAssertEqual(self.history().records.first?.delivery?.file, file)
    }

    func testReplyRecordIgnoresQuotedMessagesFromOtherChats() {
        let own = AIAssistantChatContents.peerId
        let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
        for namespace in [AIAssistantRecord.Quote.selectionNamespace, AIAssistantRecord.Quote.attachmentNamespace, Namespaces.Message.Cloud] {
            XCTAssertNil(AIAssistantChatContents.replyRecordId(EngineMessage.Id(peerId: other, namespace: namespace, id: 1), base: 0))
            XCTAssertNil(AIAssistantChatContents.replyRecordId(EngineMessage.Id(peerId: own, namespace: namespace, id: 1), base: 0))
        }
        XCTAssertNil(AIAssistantChatContents.replyRecordId(EngineMessage.Id(peerId: other, namespace: Namespaces.Message.Local, id: 1), base: 0))
        XCTAssertEqual(AIAssistantChatContents.replyRecordId(EngineMessage.Id(peerId: own, namespace: Namespaces.Message.Local, id: 1), base: 0), 1)
        let base = Int32(2) << AIAssistantChatContents.conversationIdShift
        XCTAssertEqual(AIAssistantChatContents.replyRecordId(EngineMessage.Id(peerId: own, namespace: Namespaces.Message.Local, id: base + 3), base: base), 3)
    }

    func testQuitBetweenOutboxWriteAndDraftClearDoesNotRestoreSubmittedDraft() throws {
        let original = draft("one")
        original.update(input: .init(inputText: "Send once", selectionRange: 5..<5, attributes: []), pastes: [:])
        let input = original.state.input
        original.flush()
        let queue = AIAssistantOutbox(history: history())
        _ = queue.enqueue([(input.inputText, nil)], typed: input.inputText, plan: false, replyTo: nil, quote: nil, composerRevision: original.state.revision)
        let restored = draft("one")
        restored.clearIfSubmitted(in: history())
        XCTAssertTrue(restored.state.isEmpty)
        XCTAssertEqual(history().records.count, 1)
    }
}
