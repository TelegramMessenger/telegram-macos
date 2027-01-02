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
        let writes = RecordingWrites()
        let confirmer: RecordingConfirmer
        let broker: TelegramWriteBroker
        var grants: Set<TelegramReadPermission>

        init(grants: Set<TelegramReadPermission> = TelegramWritePermission.all, approve: Bool = true, isBackground: Bool = false) {
            self.grants = grants
            confirmer = RecordingConfirmer(approve: approve)
            broker = TelegramWriteBroker(
                pluginId: "org.example.writes", pluginName: "Writes", backend: writes, confirmer: confirmer,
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
        XCTAssertTrue(archived.field("ok") == .bool(true) && archived.proposal?.exactPreviewText == "Move Design Systems to the archive" && archived.proposal?.isUndoable == true)
        XCTAssertEqual(session.writes.executed, [.init(operation: .archiveChat, values: ["peer:2:42"])])
        XCTAssertEqual(session.undo(archived).field("status"), .string("undone"))
        XCTAssertEqual(session.writes.undone, session.writes.executed)

        let pinned = session.run(.pinChat, ["peer:2:88"])
        XCTAssertEqual(pinned.proposal?.exactPreviewText, "Pin Loom Releases in the chat list")
        XCTAssertTrue(session.undo(pinned).proposal?.isDestructive == true && session.writes.undone.last == .init(operation: .pinChat, values: ["peer:2:88"]))
        XCTAssertEqual(session.undo(pinned).errorCode, TelegramAPIErrorCode.undoUnavailable.rawValue)

        let removed = session.run(.removeFromFolder, [.int(2), "peer:2:88"])
        XCTAssertEqual(removed.proposal?.exactPreviewText, "Remove Loom Releases from folder #2")
        _ = session.undo(removed)
        XCTAssertEqual(session.writes.undone.last, .init(operation: .removeFromFolder, values: [.int(2), "peer:2:88"]))

        let edited = session.run(.editMessage, ["message:2:42:0:6", "Verified on every chart."])
        XCTAssertTrue(edited.field("ok") == .bool(true) && edited.proposal?.exactPreviewText == "Verified on every chart.")
        XCTAssertEqual(edited.proposal?.fields.first { $0.label == "Current text" }?.value, "Verified on PieChart.")
        _ = session.undo(edited)
        XCTAssertEqual(session.writes.undone.last, .init(operation: .editMessage, values: ["message:2:42:0:6", "Verified on every chart."]))
        XCTAssertEqual(session.run(.editMessage, ["message:2:42:0:7", "Not mine"]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)

        XCTAssertEqual(session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6", "message:2:42:0:7"])]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertEqual(session.run(.deleteMessages, ["peer:2:88", .list(["message:2:42:0:6"])]).errorCode, TelegramAPIErrorCode.invalidArguments.rawValue)
        let deleted = session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6"])])
        XCTAssertTrue(deleted.field("ok") == .bool(true) && deleted.proposal?.isDestructive == true && deleted.proposal?.isUndoable == false && deleted.field("undoToken") == .null)
        XCTAssertEqual(session.writes.executed.filter { $0.operation == .deleteMessages }.map(\.values), [["peer:2:42", .list(["message:2:42:0:6"])]])

        let renamed = session.run(.setChatTitle, ["peer:2:42", "Release Crew"])
        XCTAssertEqual(session.writes.executed.last, .init(operation: .setChatTitle, values: ["peer:2:42", "Release Crew"]))
        _ = session.undo(renamed)
        XCTAssertEqual(session.writes.undone.last, .init(operation: .setChatTitle, values: ["peer:2:42", "Release Crew"]))
        XCTAssertEqual(session.run(.setChatTitle, ["peer:0:9", "Nope"]).errorCode, TelegramAPIErrorCode.adminRequired.rawValue)

        let topic = session.run(.createTopic, ["peer:2:42", "Release 3.0"])
        guard case let .record(result)? = topic.field("result"), let threadId = result["threadId"] else { return XCTFail() }
        for (write, outcome) in [(RecordingWrites.Write(operation: .closeTopic, values: ["peer:2:42", threadId]), session.run(.closeTopic, ["peer:2:42", threadId])), (.init(operation: .createTopic, values: ["peer:2:42", "Release 3.0"]), topic)] {
            XCTAssertEqual(session.undo(outcome).field("status"), .string("undone"))
            XCTAssertEqual(session.writes.undone.last, write)
        }
    }

    func testPermissionsBackgroundCancelledAndSecretRefusals() {
        let messagesOnly = Session(grants: [TelegramWritePermission.messagesWrite])
        XCTAssertEqual(messagesOnly.run(.addContact, ["peer:0:9", "Avery"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)
        XCTAssertEqual(messagesOnly.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)

        let contacts = Session(grants: [TelegramWritePermission.contactsWrite])
        let added = contacts.run(.addContact, ["peer:0:9", "Avery", "C."])
        XCTAssertTrue(added.field("ok") == .bool(true) && added.proposal?.permission == TelegramWritePermission.contactsWrite && contacts.writes.executed == [.init(operation: .addContact, values: ["peer:0:9", "Avery", "C."])])

        let markRead = Session(grants: [TelegramWritePermission.messagesMarkRead])
        XCTAssertEqual(markRead.run(.markTopicRead, ["peer:2:42", "7"]).proposal?.permission, TelegramWritePermission.messagesMarkRead)
        XCTAssertEqual(TelegramWriteOperation.markTopicRead.effectivePermission(from: TelegramWritePermission.all), TelegramWritePermission.messagesMarkRead)

        let bg = Session(isBackground: true)
        XCTAssertEqual(bg.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertTrue(bg.writes.executed.isEmpty)

        let declined = Session(approve: false)
        let out = declined.run(.unpinAllMessages, ["peer:2:42"])
        XCTAssertTrue(out.field("status") == .string("cancelled") && out.proposal?.isDestructive == true && declined.writes.executed.isEmpty)

        let secret = Session()
        XCTAssertNotNil(secret.run(.archiveChat, ["peer:3:5"]).errorCode)
        XCTAssertNotNil(secret.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:2:6"])]).errorCode)
        XCTAssertTrue(secret.writes.executed.isEmpty)
    }
}
