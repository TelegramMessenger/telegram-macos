import Foundation
import LoomCore
@testable import LoomTelegramAPI
import XCTest

final class LoomTelegramWriteSurfaceTests: XCTestCase {
    private struct Outcome {
        let value: Value?
        let errorCode: String?
        let proposal: TelegramWriteProposal?

        func field(_ key: String) -> Value? {
            guard case let .record(fields)? = value else { return nil }
            return fields[key]
        }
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
            case let .success(value)?:
                return Outcome(value: value, errorCode: nil, proposal: proposal)
            case let .failure(error)?:
                guard case let .record(fields) = error.value else { return Outcome(value: nil, errorCode: "?", proposal: proposal) }
                return Outcome(value: nil, errorCode: fields["code"]?.asString, proposal: proposal)
            case nil:
                return Outcome(value: nil, errorCode: nil, proposal: proposal)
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
        for operation in TelegramWriteOperation.allCases {
            let name = operation.rawValue
            XCTAssertTrue(name.hasPrefix("telegram.write."), name)
            XCTAssertFalse(operation.title.isEmpty, name)
            XCTAssertTrue(operation.summary.hasPrefix("Async confirmed write."), name)
            XCTAssertTrue(operation.example.contains(name), name)
            XCTAssertTrue(TelegramWritePermission.all.contains(operation.permission), name)
            XCTAssertTrue(operation.acceptedPermissions.contains(operation.permission), name)
            XCTAssertTrue(operation.acceptedPermissions.isSubset(of: TelegramWritePermission.all), name)
            XCTAssertFalse(operation.parameters.isEmpty, name)
            if let index = operation.targetParameter {
                XCTAssertTrue([.peerId, .messageId].contains(operation.parameters[index].kind), name)
            } else {
                XCTAssertEqual(operation, .undo)
            }
            if let index = operation.exactTextParameter {
                XCTAssertTrue(stringKinds.contains(operation.parameters[index].kind), name)
            }
            if let index = operation.ownMessagesParameter {
                XCTAssertTrue(messageKinds.contains(operation.parameters[index].kind), name)
            }
            for slot in operation.previewFields {
                if let index = slot.parameter {
                    XCTAssertTrue(operation.parameters.indices.contains(index), name)
                } else {
                    XCTAssertNotNil(slot.value, name)
                }
            }
            if operation.isGenerated {
                XCTAssertTrue(operation.exactTextParameter != nil || operation.previewSentence != nil, name)
                if operation.isDestructive {
                    XCTAssertFalse(operation.isUndoable, "\(name) is destructive and must not promise undo")
                }
            }
            XCTAssertNotNil(TelegramReadLibrary.declaration.functions.first { $0.name == name }, name)
            XCTAssertEqual(TelegramReadLibrary.requiredPermission(forFunction: name), operation == .undo ? nil : operation.permission.rawValue)
        }
        XCTAssertEqual(TelegramWriteOperation.allCases.filter(\.isGenerated).count, 17)
    }

    func testArchiveAndPinChatShowExactPreviewAndUndo() {
        let session = Session()
        let archived = session.run(.archiveChat, ["peer:2:42"])
        XCTAssertEqual(archived.field("ok"), .bool(true))
        XCTAssertEqual(archived.proposal?.exactPreviewText, "Move Design Systems to the archive")
        XCTAssertEqual(archived.proposal?.targetPeerId, "peer:2:42")
        XCTAssertEqual(archived.proposal?.isUndoable, true)
        XCTAssertTrue(session.engine.archivedPeers.contains("peer:2:42"))
        XCTAssertEqual(session.undo(archived).field("status"), .string("undone"))
        XCTAssertFalse(session.engine.archivedPeers.contains("peer:2:42"))

        let pinned = session.run(.pinChat, ["peer:2:88"])
        XCTAssertEqual(pinned.proposal?.exactPreviewText, "Pin Loom Releases in the chat list")
        XCTAssertTrue(session.engine.pinnedChats.contains("peer:2:88"))
        let undo = session.undo(pinned)
        XCTAssertEqual(undo.field("ok"), .bool(true))
        XCTAssertEqual(undo.proposal?.isDestructive, true)
        XCTAssertFalse(session.engine.pinnedChats.contains("peer:2:88"))
        XCTAssertEqual(session.undo(pinned).errorCode, TelegramAPIErrorCode.undoUnavailable.rawValue)
    }

    func testRemoveFromFolderRestoresMembershipOnUndo() {
        let session = Session()
        let removed = session.run(.removeFromFolder, [.int(2), "peer:2:88"])
        XCTAssertEqual(removed.proposal?.exactPreviewText, "Remove Loom Releases from folder #2")
        XCTAssertEqual(removed.proposal?.fields.first { $0.label == "Folder ID" }?.value, "2")
        XCTAssertFalse(session.engine.folderPeers[2]?.contains("peer:2:88") ?? true)
        _ = session.undo(removed)
        XCTAssertTrue(session.engine.folderPeers[2]?.contains("peer:2:88") ?? false)
    }

    func testEditOnlyOwnMessagesWithCurrentAndNewTextAndUndo() {
        let session = Session()
        let edited = session.run(.editMessage, ["message:2:42:0:6", "Verified on every chart."])
        XCTAssertEqual(edited.field("ok"), .bool(true))
        XCTAssertEqual(edited.proposal?.exactPreviewText, "Verified on every chart.")
        XCTAssertEqual(edited.proposal?.fields.first { $0.label == "Current text" }?.value,
                       "Verified 0 px diff on PieChart and LazyGrid release notes.")
        XCTAssertEqual(session.engine.messages(in: "peer:2:42").first { $0.id == "message:2:42:0:6" }?.text, "Verified on every chart.")
        _ = session.undo(edited)
        XCTAssertEqual(session.engine.messages(in: "peer:2:42").first { $0.id == "message:2:42:0:6" }?.text,
                       "Verified 0 px diff on PieChart and LazyGrid release notes.")

        let foreign = session.run(.editMessage, ["message:2:42:0:7", "Not mine"])
        XCTAssertEqual(foreign.errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertNil(foreign.proposal)
    }

    func testDeleteOwnMessagesIsDestructiveAndCannotBeUndone() {
        let session = Session()
        let mixed = session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6", "message:2:42:0:7"])])
        XCTAssertEqual(mixed.errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        let otherChat = session.run(.deleteMessages, ["peer:2:88", .list(["message:2:42:0:6"])])
        XCTAssertEqual(otherChat.errorCode, TelegramAPIErrorCode.invalidArguments.rawValue)

        let deleted = session.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:0:6"])])
        XCTAssertEqual(deleted.field("ok"), .bool(true))
        XCTAssertEqual(deleted.proposal?.isDestructive, true)
        XCTAssertEqual(deleted.proposal?.isUndoable, false)
        XCTAssertEqual(deleted.proposal?.exactPreviewText, "Delete message:2:42:0:6 for everyone in Design Systems")
        XCTAssertEqual(deleted.field("undoToken"), .null)
        XCTAssertNil(session.engine.messages(in: "peer:2:42").first { $0.id == "message:2:42:0:6" })
    }

    func testAdminRightsGateChatInfoAndTopics() {
        let session = Session()
        let renamed = session.run(.setChatTitle, ["peer:2:42", "Release Crew"])
        XCTAssertEqual(renamed.proposal?.exactPreviewText, "Release Crew")
        XCTAssertEqual(session.engine.chatTitles["peer:2:42"], "Release Crew")
        _ = session.undo(renamed)
        XCTAssertEqual(session.engine.chatTitles["peer:2:42"], "Design Systems")

        let notAdmin = session.run(.setChatTitle, ["peer:0:9", "Nope"])
        XCTAssertEqual(notAdmin.errorCode, TelegramAPIErrorCode.adminRequired.rawValue)
        XCTAssertNil(notAdmin.proposal)

        let topic = session.run(.createTopic, ["peer:2:42", "Release 3.0"])
        guard case let .record(result)? = topic.field("result"), let threadId = result["threadId"]?.asString else {
            return XCTFail("createTopic returned no threadId")
        }
        XCTAssertEqual(session.engine.topics["peer:2:42"]?[threadId]?.title, "Release 3.0")
        let closed = session.run(.closeTopic, ["peer:2:42", .string(threadId)])
        XCTAssertEqual(closed.proposal?.exactPreviewText, "Close topic \(threadId) in Design Systems")
        XCTAssertEqual(session.engine.topics["peer:2:42"]?[threadId]?.isClosed, true)
        _ = session.undo(closed)
        XCTAssertEqual(session.engine.topics["peer:2:42"]?[threadId]?.isClosed, false)
        _ = session.undo(topic)
        XCTAssertNil(session.engine.topics["peer:2:42"]?[threadId])
    }

    func testPermissionsForNewOperations() {
        let messagesOnly = Session(grants: [TelegramWritePermission.messagesWrite])
        XCTAssertEqual(messagesOnly.run(.addContact, ["peer:0:9", "Avery"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)
        XCTAssertEqual(messagesOnly.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.permissionDenied.rawValue)

        let contacts = Session(grants: [TelegramWritePermission.contactsWrite])
        let added = contacts.run(.addContact, ["peer:0:9", "Avery", "C."])
        XCTAssertEqual(added.field("ok"), .bool(true))
        XCTAssertEqual(added.proposal?.permission, TelegramWritePermission.contactsWrite)
        XCTAssertEqual(added.proposal?.exactPreviewText, "Add Avery Chen to contacts as Avery C.")
        XCTAssertEqual(added.proposal?.fields.first { $0.label == "Phone number" }?.value, "Not shared")
        XCTAssertEqual(contacts.engine.contacts["peer:0:9"], "Avery C.")

        let markRead = Session(grants: [TelegramWritePermission.messagesMarkRead])
        let topicRead = markRead.run(.markTopicRead, ["peer:2:42", "7"])
        XCTAssertEqual(topicRead.field("ok"), .bool(true))
        XCTAssertEqual(topicRead.proposal?.permission, TelegramWritePermission.messagesMarkRead)
        XCTAssertEqual(TelegramWriteOperation.markTopicRead.effectivePermission(from: TelegramWritePermission.all), TelegramWritePermission.messagesMarkRead)
    }

    func testBackgroundAndCancelledWritesNeverTouchTheEngine() {
        let background = Session(isBackground: true)
        XCTAssertEqual(background.run(.archiveChat, ["peer:2:42"]).errorCode, TelegramAPIErrorCode.confirmationUnavailable.rawValue)
        XCTAssertTrue(background.engine.archivedPeers.isEmpty)
        XCTAssertTrue(background.engine.generatedWrites.isEmpty)

        let declined = Session(approve: false)
        let outcome = declined.run(.unpinAllMessages, ["peer:2:42"])
        XCTAssertEqual(outcome.field("status"), .string("cancelled"))
        XCTAssertEqual(outcome.proposal?.isDestructive, true)
        XCTAssertTrue(declined.engine.generatedWrites.isEmpty)

        let secret = Session()
        XCTAssertNotNil(secret.run(.archiveChat, ["peer:3:5"]).errorCode)
        XCTAssertNotNil(secret.run(.deleteMessages, ["peer:2:42", .list(["message:2:42:2:6"])]).errorCode)
        XCTAssertTrue(secret.engine.generatedWrites.isEmpty)
    }
}
