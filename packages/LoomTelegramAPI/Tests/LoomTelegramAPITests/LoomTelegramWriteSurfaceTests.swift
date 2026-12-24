import Foundation
import LoomCore
@testable import LoomTelegramAPI
import XCTest

final class LoomTelegramWriteSurfaceTests: XCTestCase {
    private struct Outcome {
        let value: Value?
        let errorCode: String?
        let proposal: TelegramWriteProposal?
        func field(_ key: String) -> Value? { guard case let .record(fields)? = value else { return nil }; return fields[key] }
    }

    private final class Session {
        let engine = TelegramMockFixtures.standard()
        let confirmer: TelegramMockConfirmer
        let broker: TelegramWriteBroker
        var grants: Set<TelegramReadPermission>

        init(grants: Set<TelegramReadPermission> = TelegramWritePermission.all, approve: Bool = true, isBackground: Bool = false) {
            self.grants = grants
            confirmer = TelegramMockConfirmer(approve: approve)
            broker = TelegramWriteBroker(
                pluginId: "org.example.writes", pluginName: "Writes", backend: engine, confirmer: confirmer,
                journal: engine.journal,
                limits: TelegramWriteLimits(burst: 100, writesPerSecond: 100, minCooldownAfterCancel: 0, maxPendingConfirmations: 4),
                isBackground: isBackground
            )
        }

        func run(_ operation: TelegramWriteOperation, _ values: [Value]) -> Outcome {
            let before = confirmer.proposals.count
            var delivered: Result<Value, LoomCallError>?
            let token = LoomCallToken { delivered = $0 }
            let grants = self.grants
            broker.invoke(operation, values: values, trust: .user, grants: grants,
                          call: LoomCall(trust: .user, token: token, send: { _, _ in }), currentGrants: { grants })
            let proposal = confirmer.proposals.count > before ? confirmer.proposals.last : nil
            switch delivered {
            case let .success(value)?: return Outcome(value: value, errorCode: nil, proposal: proposal)
            case let .failure(error)?:
                guard case let .record(fields) = error.value else { return Outcome(value: nil, errorCode: "?", proposal: proposal) }
                return Outcome(value: nil, errorCode: fields["code"]?.asString, proposal: proposal)
            case nil: return Outcome(value: nil, errorCode: nil, proposal: proposal)
            }
        }

        func undo(_ outcome: Outcome) -> Outcome {
            guard let token = outcome.field("undoToken")?.asString else { return Outcome(value: nil, errorCode: "noToken", proposal: nil) }
            return run(.undo, [.string(token)])
        }
    }

    func testEveryOperationCarriesConsistentGeneratedMetadata() {
        let stringKinds: [TelegramReadParameter.Kind] = [.string, .writeText, .draftText, .pollQuestion]
        let messageKinds: [TelegramReadParameter.Kind] = [.messageId, .messageIds, .nonemptyMessageIds]
        for op in TelegramWriteOperation.allCases {
            let name = op.rawValue
            XCTAssertTrue(name.hasPrefix("telegram.write.") && !op.title.isEmpty && op.summary.hasPrefix("Async confirmed write.") && op.example.contains(name), name)
            XCTAssertTrue(TelegramWritePermission.all.contains(op.permission) && op.acceptedPermissions.contains(op.permission) && op.acceptedPermissions.isSubset(of: TelegramWritePermission.all) && !op.parameters.isEmpty, name)
            if let i = op.targetParameter { XCTAssertTrue([.peerId, .messageId].contains(op.parameters[i].kind), name) } else { XCTAssertEqual(op, .undo) }
            if let i = op.exactTextParameter { XCTAssertTrue(stringKinds.contains(op.parameters[i].kind), name) }
            if let i = op.ownMessagesParameter { XCTAssertTrue(messageKinds.contains(op.parameters[i].kind), name) }
            for slot in op.previewFields { if let i = slot.parameter { XCTAssertTrue(op.parameters.indices.contains(i), name) } else { XCTAssertNotNil(slot.value, name) } }
            if op.isGenerated {
                XCTAssertTrue(op.exactTextParameter != nil || op.previewSentence != nil, name)
                if op.isDestructive { XCTAssertFalse(op.isUndoable, name) }
            }
            XCTAssertNotNil(TelegramReadLibrary.declaration.functions.first { $0.name == name }, name)
            XCTAssertEqual(TelegramReadLibrary.requiredPermission(forFunction: name), op == .undo ? nil : op.permission.rawValue)
        }
        XCTAssertEqual(TelegramWriteOperation.allCases.filter(\.isGenerated).count, 17)
    }

    func testChatFolderMessageOwnershipAndAdminOperations() {
        let session = Session()
        let archived = session.run(.archiveChat, ["peer:2:42"])
        XCTAssertTrue(archived.field("ok") == .bool(true) && archived.proposal?.exactPreviewText == "Move Design Systems to the archive" && archived.proposal?.isUndoable == true && session.engine.archivedPeers.contains("peer:2:42"))
        XCTAssertEqual(session.undo(archived).field("status"), .string("undone"))
        XCTAssertFalse(session.engine.archivedPeers.contains("peer:2:42"))

        let pinned = session.run(.pinChat, ["peer:2:88"])
        XCTAssertTrue(pinned.proposal?.exactPreviewText == "Pin Loom Releases in the chat list" && session.engine.pinnedChats.contains("peer:2:88"))
        XCTAssertTrue(session.undo(pinned).proposal?.isDestructive == true && !session.engine.pinnedChats.contains("peer:2:88"))
        XCTAssertEqual(session.undo(pinned).errorCode, TelegramAPIErrorCode.undoUnavailable.rawValue)

        let removed = session.run(.removeFromFolder, [.int(2), "peer:2:88"])
        XCTAssertTrue(removed.proposal?.exactPreviewText == "Remove Loom Releases from folder #2" && !(session.engine.folderPeers[2]?.contains("peer:2:88") ?? true))
        _ = session.undo(removed)
        XCTAssertTrue(session.engine.folderPeers[2]?.contains("peer:2:88") ?? false)

        let edited = session.run(.editMessage, ["message:2:42:0:6", "Verified on every chart."])
        XCTAssertTrue(edited.field("ok") == .bool(true) && edited.proposal?.exactPreviewText == "Verified on every chart.")
        XCTAssertEqual(edited.proposal?.fields.first { $0.label == "Current text" }?.value, "Verified 0 px diff on PieChart and LazyGrid release notes.")
        _ = session.undo(edited)
        XCTAssertEqual(session.engine.messages(in: "peer:2:42").first { $0.id == "message:2:42:0:6" }?.text, "Verified 0 px diff on PieChart and LazyGrid release notes.")
        XCTAssertEqual(session.run(.editMessage, ["message:2:42:0:7", "Not mine"]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)

        XCTAssertEqual(session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6", "message:2:42:0:7"])]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertEqual(session.run(.deleteMessages, ["peer:2:88", .list(["message:2:42:0:6"])]).errorCode, TelegramAPIErrorCode.invalidArguments.rawValue)
        let deleted = session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6"])])
        XCTAssertTrue(deleted.field("ok") == .bool(true) && deleted.proposal?.isDestructive == true && deleted.proposal?.isUndoable == false && deleted.field("undoToken") == .null)
        XCTAssertNil(session.engine.messages(in: "peer:2:42").first { $0.id == "message:2:42:0:6" })

        let renamed = session.run(.setChatTitle, ["peer:2:42", "Release Crew"])
        XCTAssertEqual(session.engine.chatTitles["peer:2:42"], "Release Crew")
        _ = session.undo(renamed)
        XCTAssertEqual(session.engine.chatTitles["peer:2:42"], "Design Systems")
        XCTAssertEqual(session.run(.setChatTitle, ["peer:0:9", "Nope"]).errorCode, TelegramAPIErrorCode.adminRequired.rawValue)

        let topic = session.run(.createTopic, ["peer:2:42", "Release 3.0"])
        guard case let .record(result)? = topic.field("result"), let tid = result["threadId"]?.asString else { return XCTFail() }
        let closed = session.run(.closeTopic, ["peer:2:42", .string(tid)])
        XCTAssertEqual(session.engine.topics["peer:2:42"]?[tid]?.isClosed, true)
        _ = session.undo(closed)
        XCTAssertEqual(session.engine.topics["peer:2:42"]?[tid]?.isClosed, false)
        _ = session.undo(topic)
        XCTAssertNil(session.engine.topics["peer:2:42"]?[tid])
    }

    private final class LiveList {
        private(set) var rows: [Value] = []
        private(set) var deltas: [[LoomListOp]] = []
        private var stop: (() -> Void)?

        init(_ engine: TelegramMockEngine, _ peer: String) throws {
            let arguments = try XCTUnwrap(TelegramReadArguments(TelegramReadSource.chatsLastMessages.parameters, [.string(peer), .int(30)]))
            stop = engine.startIncremental(.chatsLastMessages, arguments: arguments, emitSnapshot: { [weak self] in self?.rows = $0.asList ?? [] },
                                           emitDelta: { [weak self] in self?.apply($0.ops) }, complete: {})
        }

        deinit { stop?() }

        func take() -> [[LoomListOp]] {
            defer { deltas = [] }
            return deltas
        }

        private func apply(_ ops: [LoomListOp]) {
            deltas.append(ops)
            for op in ops {
                switch op {
                case let .insert(index, record): rows.insert(record, at: index)
                case let .remove(key, index?):
                    XCTAssertEqual(key, Self.id(rows[index]))
                    rows.remove(at: index)
                case let .patch(key, fields, index?):
                    XCTAssertEqual(key, Self.id(rows[index]))
                    guard case let .record(record) = rows[index] else { return XCTFail("record") }
                    rows[index] = .record(Dictionary(uniqueKeysWithValues: record.map { ($0.key, fields[$0.key] ?? $0.value) }))
                default: XCTFail("\(op)")
                }
            }
        }

        private static func id(_ row: Value) -> Value? {
            guard case let .record(fields) = row else { return nil }
            return fields["id"]
        }
    }

    func testEveryMessageWriteAndItsUndoKeepsTheLiveListCurrent() throws {
        let session = Session(), peer = "peer:2:42", linked = "message:2:42:0:8", own = "message:2:42:0:6"
        let live = try LiveList(session.engine, peer)
        func check(_ name: String, _ outcome: Outcome, _ count: Int, line: UInt = #line) {
            XCTAssertNil(outcome.errorCode, name, line: line)
            let deltas = live.take()
            XCTAssertEqual(deltas.map(\.count), count == 0 ? [] : [count], name, line: line)
            XCTAssertEqual(live.rows, session.engine.messages(in: peer).map(\.value), name, line: line)
        }
        let writes: [(TelegramWriteOperation, [Value], Int)] = [
            (.sendText, [.string(peer), .string("one")], 1),
            (.reply, [.string(peer), .string(linked), .string("two")], 1),
            (.forward, [.string(peer), .list([.string(linked), .string(own)]), .string(peer)], 2),
            (.createPoll, [.string(peer), .string("Which?"), .list([.string("a"), .string("b")])], 1),
            (.react, [.string(own), .string("🔥")], 1),
            (.pin, [.string(peer), .string(linked)], 1),
            (.editMessage, [.string(own), .string("Edited")], 1),
        ]
        for (operation, values, count) in writes {
            let outcome = session.run(operation, values)
            check(operation.rawValue, outcome, count)
            check("undo \(operation.rawValue)", session.undo(outcome), count)
        }
        for (operation, values) in [(TelegramWriteOperation.react, [.string(own), .string("🔥")]), (.pin, [.string(peer), .string(linked)]),
                                    (.editMessage, [.string(own), .string("Edited")]), (.unpin, [.string(peer), .string(linked)])] as [(TelegramWriteOperation, [Value])] {
            check(operation.rawValue, session.run(operation, values), 1)
            check("repeated \(operation.rawValue)", session.run(operation, values), 0)
        }
        session.engine.pushIncrementalInsert(peerId: peer, message: TelegramMockEngine.StoredMessage(
            id: "message:2:42:0:900", peerId: peer, authorId: nil, author: .null, text: "new", timestamp: 1_795_500_000, isIncoming: true, isRead: false))
        _ = live.take()
        check("markRead", session.run(.markRead, [.string(peer)]), 1)
        check("repeated markRead", session.run(.markRead, [.string(peer)]), 0)
        check("unpinAllMessages", session.run(.unpinAllMessages, [.string(peer)]), 1)
        check("repeated unpinAllMessages", session.run(.unpinAllMessages, [.string(peer)]), 0)
    }

    func testDeltasOfWritesArriveInTheOrderOfServerUpdates() throws {
        let peer = "peer:2:42", written = Session(), served = TelegramMockFixtures.standard()
        let writes = try LiveList(written.engine, peer), updates = try LiveList(served, peer)
        for text in ["one", "two"] { XCTAssertNil(written.run(.sendText, [.string(peer), .string(text)]).errorCode) }
        let (first, second) = (written.engine.messages(in: peer)[1], written.engine.messages(in: peer)[0])
        XCTAssertNil(written.run(.pin, [.string(peer), .string(first.id)]).errorCode)
        XCTAssertNil(written.run(.deleteMessages, [.string(peer), .list([.string(second.id)])]).errorCode)
        for message in [first, second] { served.pushIncrementalInsert(peerId: peer, message: message) }
        served.pushIncrementalPatch(peerId: peer, messageId: first.id, fields: ["isPinned": .bool(true)])
        served.pushIncrementalRemove(peerId: peer, messageId: second.id)
        XCTAssertEqual(writes.take(), updates.take())
        XCTAssertEqual(writes.rows, updates.rows)
    }

    func testPermissionsBackgroundCancelledAndSecretRefusals() {
        let messagesOnly = Session(grants: [TelegramWritePermission.messagesWrite])
        XCTAssertEqual(messagesOnly.run(.addContact, ["peer:0:9", "Avery"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)
        XCTAssertEqual(messagesOnly.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)

        let contacts = Session(grants: [TelegramWritePermission.contactsWrite])
        let added = contacts.run(.addContact, ["peer:0:9", "Avery", "C."])
        XCTAssertTrue(added.field("ok") == .bool(true) && added.proposal?.permission == TelegramWritePermission.contactsWrite && contacts.engine.contacts["peer:0:9"] == "Avery C.")

        let markRead = Session(grants: [TelegramWritePermission.messagesMarkRead])
        XCTAssertEqual(markRead.run(.markTopicRead, ["peer:2:42", "7"]).proposal?.permission, TelegramWritePermission.messagesMarkRead)
        XCTAssertEqual(TelegramWriteOperation.markTopicRead.effectivePermission(from: TelegramWritePermission.all), TelegramWritePermission.messagesMarkRead)

        let bg = Session(isBackground: true)
        XCTAssertEqual(bg.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertTrue(bg.engine.archivedPeers.isEmpty && bg.engine.generatedWrites.isEmpty)

        let declined = Session(approve: false)
        let out = declined.run(.unpinAllMessages, ["peer:2:42"])
        XCTAssertTrue(out.field("status") == .string("cancelled") && out.proposal?.isDestructive == true && declined.engine.generatedWrites.isEmpty)

        let secret = Session()
        XCTAssertNotNil(secret.run(.archiveChat, ["peer:3:5"]).errorCode)
        XCTAssertNotNil(secret.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:2:6"])]).errorCode)
        XCTAssertTrue(secret.engine.generatedWrites.isEmpty)
    }
}
