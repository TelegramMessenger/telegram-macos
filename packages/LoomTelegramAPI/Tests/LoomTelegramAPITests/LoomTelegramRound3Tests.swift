import LoomCompiler
import LoomCore
@testable import LoomTelegramAPI
import XCTest

final class RecordingConfirmer: TelegramWriteConfirmer {
    private let approve: Bool
    private(set) var proposals: [TelegramWriteProposal] = []

    init(approve: Bool = true) { self.approve = approve }

    func confirmWrite(_ proposal: TelegramWriteProposal, authority: TelegramWriteHostAuthority, completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void) {
        proposals.append(proposal)
        completion(approve ? proposal.approve(hostAuthority: authority) : nil)
    }
}

final class RecordingWrites: TelegramWriteBackend {
    struct Write: Equatable {
        let operation: TelegramWriteOperation
        let values: [Value]
    }

    private static let previous: Value = "the value before the write"
    private let admins: Set<String>
    private(set) var executed: [Write] = []
    private(set) var undone: [Write] = []

    init(admins: Set<String> = ["peer:2:42", "peer:2:88"]) { self.admins = admins }

    func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String? {
        ["peer:2:42": "Design Systems", "peer:2:88": "Loom Releases", "peer:0:9": "Avery Chen"][peerId.string]
    }

    func canPinMessages(in peerId: TelegramReadPeerID) -> Bool { admins.contains(peerId.string) }
    func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool { canPinMessages(in: peerId) }
    func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]? {
        ids.allSatisfy { $0.string == "message:2:42:0:6" } ? ids.map { _ in "Verified on PieChart." } : nil
    }

    func executeWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {
        executed.append(Write(operation: operation, values: arguments.rawValues))
        completion(.success(TelegramWriteExecutionResult(
            result: TelegramWriteUndoPayload.result(operation, arguments: arguments, extra: operation == .createTopic ? ["threadId": "7"] : [:]),
            undoPayload: operation.isUndoable ? TelegramWriteUndoPayload.make(operation, arguments: arguments, previous: Self.previous) : nil)))
    }

    func executeUndo(originalOperation: TelegramWriteOperation, undoPayload: Value, completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        guard let original = TelegramWriteUndoPayload.restore(originalOperation, from: undoPayload), original.previous == Self.previous else { return completion(.failure(TelegramAPIError(.undoUnavailable))) }
        undone.append(Write(operation: originalOperation, values: original.arguments.rawValues))
        completion(.success(.record([:])))
    }
}

final class LoomTelegramRound3Tests: XCTestCase {
    private final class CustomConfirmer: TelegramWriteConfirmer {
        let handler: (TelegramWriteProposal, TelegramWriteHostAuthority, @escaping (TelegramWriteConfirmationReceipt?) -> Void) -> Void

        init(_ handler: @escaping (TelegramWriteProposal, TelegramWriteHostAuthority, @escaping (TelegramWriteConfirmationReceipt?) -> Void) -> Void) {
            self.handler = handler
        }

        func confirmWrite(_ proposal: TelegramWriteProposal, authority: TelegramWriteHostAuthority, completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void) {
            handler(proposal, authority, completion)
        }
    }

    private final class TenKDirectBackend: TelegramReadBackend {
        let messages: [Value]
        private(set) var starts = 0
        private var emitSnapshot: ((Value) -> Void)?

        init(count: Int) {
            var list: [Value] = []
            list.reserveCapacity(count)
            for i in 0..<count {
                list.append(TelegramReadRecords.message(
                    id: .string("message:2:42:0:\(i + 1)"),
                    peerId: "peer:2:42",
                    text: "Message #\(i + 1)",
                    timestamp: 1_795_000_000 + i,
                    isIncoming: (i & 1) == 0,
                    isRead: true
                ))
            }
            self.messages = list
        }

        func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
            starts += 1
            emitSnapshot = emit
            emit(.list(messages))
            return { [weak self] in self?.emitSnapshot = nil }
        }

        func pushSnapshot(_ list: [Value]) {
            emitSnapshot?(.list(list))
        }

        func pushPage(_ page: Value) {
            emitSnapshot?(page)
        }
    }

    private final class EventBusBackend: TelegramReadBackend {
        let bus = TelegramEventBus()

        func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
            guard let kind = TelegramEventKind(source: source) else { return {} }
            let limits = TelegramEventLimits(maxActiveStreams: 12, maxEventsPerMinute: 120, burst: 20, eventsPerSecond: 20, coalesceWindow: 0.01)
            return bus.subscribe(pluginId: "org.example.events", kind: kind, filter: .from(kind: kind, arguments: arguments), limits: limits, emit: emit) ?? {}
        }
    }

    private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func waitFor(_ timeout: TimeInterval = 3.0, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { pump(0.01) }
        return condition()
    }

    private static let allGrants = Set(TelegramReadSource.allCases.map(\.permission)).union(TelegramWritePermission.all)

    private func writeLibraries(
        _ pluginId: String, _ writes: RecordingWrites, _ confirmer: TelegramWriteConfirmer?, grants: Set<TelegramReadPermission> = allGrants,
        limits: TelegramWriteLimits = TelegramWriteLimits(), journal: TelegramWriteJournal = TelegramWriteJournal(), isBackground: Bool = false,
        visibility: @escaping () -> TelegramReadVisibility = { TelegramReadVisibility(hiddenPeerIds: ["peer:0:777"], isPrivate: false) },
        scheduledMutePolicy: ((TelegramReadPeerID, TelegramWriteOperation, Int?) -> Bool)? = nil
    ) -> LoomLibraries {
        TelegramReadLibrary.make(
            backend: TelegramReadMockBackend(), writeBackend: writes, confirmer: confirmer, journal: journal, pluginId: pluginId,
            isBackground: isBackground, visibility: visibility, scheduledMutePolicy: scheduledMutePolicy, grants: grants, writeLimits: limits)
    }

    private func recordField(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(r)? = value else { return nil }
        return r[key]
    }

    func testEventStreamsAllNineTypedPayloadsAndFiltering() throws {
        let backend = EventBusBackend()
        let libs = TelegramReadLibrary.make(backend: backend, grants: Set(TelegramReadSource.allCases.map(\.permission)))
        let source = try loomFixture("EventStreamsAllNineTypedPayloadsAndFiltering")
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }

        let peer42 = try XCTUnwrap(TelegramReadPeerID("peer:2:42"))
        let peer9 = try XCTUnwrap(TelegramReadPeerID("peer:0:9"))
        let msg7 = try XCTUnwrap(TelegramReadMessageID("message:2:42:0:7"))
        let msgVal = TelegramReadRecords.message(id: "message:2:42:0:77", peerId: "peer:2:42", text: "Please deploy now @me", timestamp: 100, isIncoming: true)

        backend.bus.publish(TelegramEvent(
            kind: .newMessage, timestamp: 100, peerId: peer42, messageId: TelegramReadMessageID("message:2:42:0:76"),
            payload: TelegramEventRecords.newMessage(timestamp: 100, peerId: "peer:2:42", messageId: "message:2:42:0:76", message: msgVal, isIncoming: true, isMention: false),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: false, text: "plain deploy")
        ))
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "evMsg"), .null)

        backend.bus.publish(TelegramEvent(
            kind: .newMessage, timestamp: 101, peerId: peer42, messageId: TelegramReadMessageID("message:2:42:0:77"),
            payload: TelegramEventRecords.newMessage(timestamp: 101, peerId: "peer:2:42", messageId: "message:2:42:0:77", message: msgVal, isIncoming: true, isMention: true),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: true, text: "Please deploy now @me")
        ))
        backend.bus.publish(TelegramEvent(
            kind: .edit, timestamp: 102, peerId: peer42, messageId: msg7,
            payload: TelegramEventRecords.edit(timestamp: 102, peerId: "peer:2:42", messageId: msg7.string, message: msgVal, previousText: "old", editedAt: 102)
        ))
        backend.bus.publish(TelegramEvent(
            kind: .delete, timestamp: 103, peerId: peer42,
            payload: TelegramEventRecords.delete(timestamp: 103, peerId: "peer:2:42", messageIds: ["message:2:42:0:5"])
        ))
        backend.bus.publish(TelegramEvent(
            kind: .reaction, timestamp: 104, peerId: peer42, messageId: msg7,
            payload: TelegramEventRecords.reaction(timestamp: 104, peerId: "peer:2:42", messageId: msg7.string, reactions: .list([]), added: .list([.string("🔥")]))
        ))
        backend.bus.publish(TelegramEvent(
            kind: .readState, timestamp: 105, peerId: peer42,
            payload: TelegramEventRecords.readState(timestamp: 105, peerId: "peer:2:42", maxIncomingReadId: 77, maxOutgoingReadId: 70, unreadCount: 0)
        ))
        backend.bus.publish(TelegramEvent(
            kind: .typing, timestamp: 106, peerId: peer42,
            payload: TelegramEventRecords.typing(timestamp: 106, peerId: "peer:2:42", activities: [TelegramEventRecords.typingActivity(peerId: "peer:0:9", activity: "typing")])
        ))
        backend.bus.publish(TelegramEvent(
            kind: .chatListChange, timestamp: 107, peerId: peer42,
            payload: TelegramEventRecords.chatListChange(timestamp: 107, folder: "archive", changeKind: "updated", peerIds: ["peer:2:88"]),
            metadata: TelegramEventMetadata(folder: "archive")
        ))
        backend.bus.publish(TelegramEvent(
            kind: .chatListChange, timestamp: 108, peerId: peer42,
            payload: TelegramEventRecords.chatListChange(timestamp: 108, folder: "root", changeKind: "updated", peerIds: ["peer:2:42"]),
            metadata: TelegramEventMetadata(folder: "root")
        ))
        backend.bus.publish(TelegramEvent(
            kind: .call, timestamp: 109, peerId: peer9,
            payload: TelegramEventRecords.call(timestamp: 109, peerId: "peer:0:9", callId: "c-ring", state: "ringing", isIncoming: true, isVideo: false),
            metadata: TelegramEventMetadata(callScope: "incoming")
        ))
        backend.bus.publish(TelegramEvent(
            kind: .call, timestamp: 110, peerId: peer9,
            payload: TelegramEventRecords.call(timestamp: 110, peerId: "peer:0:9", callId: "c-missed", state: "missed", isIncoming: true, isVideo: true),
            metadata: TelegramEventMetadata(callScope: "missed")
        ))
        backend.bus.publish(TelegramEvent(
            kind: .storyPosted, timestamp: 111, peerId: peer9,
            payload: TelegramEventRecords.storyPosted(timestamp: 111, peerId: "peer:0:9", storyId: 404, story: .record(["id": .int(404)]))
        ))
        _ = rt.flush()

        XCTAssertEqual(recordField(rt.value(of: "evMsg"), "kind"), .string("newMessage"))
        XCTAssertEqual(recordField(rt.value(of: "evMsg"), "seq"), .int(1))
        XCTAssertEqual(recordField(rt.value(of: "evEdit"), "previousText"), .string("old"))
        XCTAssertEqual(recordField(rt.value(of: "evDel"), "kind"), .string("delete"))
        XCTAssertEqual(recordField(rt.value(of: "evReact"), "kind"), .string("reaction"))
        XCTAssertEqual(recordField(rt.value(of: "evRead"), "maxIncomingReadId"), .int(77))
        XCTAssertEqual(recordField(rt.value(of: "evType"), "activeCount"), .int(1))
        XCTAssertEqual(recordField(rt.value(of: "evChat"), "folder"), .string("root"))
        XCTAssertEqual(recordField(rt.value(of: "evCall"), "callId"), .string("c-missed"))
        XCTAssertEqual(recordField(rt.value(of: "evStory"), "storyId"), .int(404))
    }

    func testIncomingCallEventMatchesItsScope() {
        func scopes(_ state: String, isGroup: Bool = false) -> [String] {
            let event = TelegramEvent.incomingCall(timestamp: 1, peerId: "peer:0:9", callId: "c", state: state, isVideo: false, isGroup: isGroup)
            return ["incoming", "missed", "group"].filter { TelegramEventFilter(scope: $0).matches(event) }
        }

        XCTAssertEqual(scopes("ringing"), ["incoming"])
        XCTAssertEqual(scopes("ringing", isGroup: true), ["group"])
        XCTAssertEqual(scopes("missed"), ["missed"])
    }

    func testEventStreamsReleaseUpstreamOnCancelAndBusTeardown() throws {
        final class Resource {}
        var bus: TelegramEventBus? = TelegramEventBus()
        var stopped = 0
        weak var retained: Resource?
        func subscribe() throws -> () -> Void {
            try XCTUnwrap(bus?.subscribe(pluginId: "observer", kind: .typing, upstream: { _ in
                let resource = Resource()
                retained = resource
                return {
                    withExtendedLifetime(resource) { stopped += 1 }
                }
            }, emit: { _ in }))
        }

        let cancel = try subscribe()
        XCTAssertNotNil(retained)
        cancel()
        XCTAssertNil(retained)
        cancel()
        XCTAssertEqual(stopped, 1)
        XCTAssertEqual(bus?.stats.activeStreams, 0)

        let lateCancel = try subscribe()
        XCTAssertNotNil(retained)
        bus = nil
        XCTAssertNil(retained)
        XCTAssertEqual(stopped, 2)
        lateCancel()
        XCTAssertEqual(stopped, 2)
    }

    func testEventBusCoalescingRateLimitsBudgetsAndHiddenChats() throws {
        var fakeTime: TimeInterval = 1_000
        let hiddenPeer = try XCTUnwrap(TelegramReadPeerID("peer:0:888"))
        XCTAssertNil(TelegramReadPeerID("peer:3:999"))
        let secretPeer = TelegramReadPeerID(namespace: 3, id: 999)
        let visiblePeer = try XCTUnwrap(TelegramReadPeerID("peer:2:42"))
        let bus = TelegramEventBus(
            visibility: TelegramReadVisibility(hiddenPeerIds: ["peer:0:888"], isPrivate: false),
            now: { fakeTime }
        )

        var receivedDeletes: [Value] = []
        let limits = TelegramEventLimits(maxActiveStreams: 2, maxEventsPerMinute: 4, burst: 1, eventsPerSecond: 1, coalesceWindow: 0.02, maxPayloadBytes: 32 * 1024)
        let cancelDel = try XCTUnwrap(bus.subscribe(pluginId: "plug.a", kind: .delete, filter: TelegramEventFilter(), limits: limits) { value in
            receivedDeletes.append(value)
        })
        defer { cancelDel() }

        let cancelChat = try XCTUnwrap(bus.subscribe(pluginId: "plug.a", kind: .chatListChange, filter: TelegramEventFilter(), limits: limits) { _ in })
        defer { cancelChat() }
        XCTAssertNil(bus.subscribe(pluginId: "plug.a", kind: .typing, filter: TelegramEventFilter(), limits: limits) { _ in })

        bus.publish(TelegramEvent(kind: .delete, timestamp: 1, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 1, peerId: visiblePeer.string, messageIds: ["message:2:42:0:1"])))
        XCTAssertEqual(receivedDeletes.count, 1)
        XCTAssertEqual(recordField(receivedDeletes[0], "seq"), .int(1))

        bus.publish(TelegramEvent(kind: .delete, timestamp: 2, peerId: hiddenPeer, payload: TelegramEventRecords.delete(timestamp: 2, peerId: hiddenPeer.string, messageIds: ["message:0:888:0:1"])))
        bus.publish(TelegramEvent(kind: .delete, timestamp: 3, peerId: secretPeer, payload: TelegramEventRecords.delete(timestamp: 3, peerId: secretPeer.string, messageIds: ["message:3:999:0:1"])))
        XCTAssertEqual(bus.stats.droppedHiddenCount, 2)

        bus.publish(TelegramEvent(kind: .delete, timestamp: 4, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 4, peerId: visiblePeer.string, messageIds: ["message:2:42:0:2"])))
        bus.publish(TelegramEvent(kind: .delete, timestamp: 5, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 5, peerId: visiblePeer.string, messageIds: ["message:2:42:0:3"])))
        fakeTime += 2.0
        XCTAssertTrue(waitFor(2.0) { receivedDeletes.count >= 2 })
        XCTAssertEqual(recordField(receivedDeletes[1], "seq"), .int(2))
        XCTAssertEqual(recordField(receivedDeletes[1], "coalescedCount"), .int(2))
        if case let .list(mergedIds)? = recordField(receivedDeletes[1], "messageIds") {
            XCTAssertEqual(Set(mergedIds.compactMap(\.asString)), ["message:2:42:0:2", "message:2:42:0:3"])
        } else {
            XCTFail("Expected coalesced messageIds")
        }

        fakeTime += 2.0
        bus.publish(TelegramEvent(kind: .delete, timestamp: 6, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 6, peerId: visiblePeer.string, messageIds: ["message:2:42:0:4"])))
        fakeTime += 2.0
        bus.publish(TelegramEvent(kind: .delete, timestamp: 7, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 7, peerId: visiblePeer.string, messageIds: ["message:2:42:0:5"])))
        fakeTime += 2.0
        bus.publish(TelegramEvent(kind: .delete, timestamp: 8, peerId: visiblePeer, payload: TelegramEventRecords.delete(timestamp: 8, peerId: visiblePeer.string, messageIds: ["message:2:42:0:6"])))
        XCTAssertGreaterThan(bus.stats.droppedBudgetCount, 0)

        var privateReceived: [Value] = []
        let cancelPrivate = try XCTUnwrap(bus.subscribe(pluginId: "plug.b", kind: .typing, filter: TelegramEventFilter()) { val in
            privateReceived.append(val)
        })
        defer { cancelPrivate() }
        bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: ["peer:0:888"], isPrivate: true))
        bus.publish(TelegramEvent(kind: .typing, timestamp: 9, peerId: visiblePeer, payload: TelegramEventRecords.typing(timestamp: 9, peerId: visiblePeer.string, activities: [])))
        XCTAssertEqual(privateReceived, [TelegramReadVisibility.suspended])
    }

    func testConfirmedWritesAllOperationsUndoAndJournal() throws {
        let writes = RecordingWrites(), confirmer = RecordingConfirmer(), journal = TelegramWriteJournal()
        let libs = writeLibraries("org.example.writer", writes, confirmer,
                                  limits: TelegramWriteLimits(burst: 50, writesPerSecond: 50, minCooldownAfterCancel: 0.01, maxPendingConfirmations: 2), journal: journal)
        let futureTs = Int(Date().timeIntervalSince1970) + 3600
        let handlers: [(String, String, String)] = [
            ("runSend", "", #"telegram.write.sendText("peer:2:42", "Hello confirmed world")"#),
            ("runReply", "", #"telegram.write.reply("peer:2:42", "message:2:42:0:7", "Replying cleanly")"#),
            ("runReact", "", #"telegram.write.react("message:2:42:0:7", "🎉", false)"#),
            ("runMarkRead", "", #"telegram.write.markRead("peer:2:42", "message:2:42:0:9")"#),
            ("runDraft", "", #"telegram.write.saveDraft("peer:2:42", "Draft message text")"#),
            ("runPin", "", #"telegram.write.pin("peer:2:42", "message:2:42:0:9", true, true)"#),
            ("runUnpin", "", #"telegram.write.unpin("peer:2:42", "message:2:42:0:7")"#),
            ("runFolder", "", #"telegram.write.addToFolder(2, "peer:0:9")"#),
            ("runMute", "", #"telegram.write.mute("peer:2:42", 3600)"#),
            ("runUnmute", "", #"telegram.write.unmute("peer:2:42")"#),
            ("runSchedule", "", #"telegram.write.scheduleMessage("peer:2:42", "Scheduled note", \#(futureTs))"#),
            ("runPoll", "", #"telegram.write.createPoll("peer:2:42", "Ship Round 3?", ["Yes", "Definitely"])"#),
            ("runUndo", "tok", "telegram.write.undo(tok)"),
        ]
        let source = (["import telegram", "state lastResult = nil", #"state lastError = """#]
            + handlers.map { "on \($0.0)(\($0.1)) { try { lastResult = await \($0.2) } catch e { lastError = e.code } }" }
            + [#"Text("Writer")"#]).joined(separator: "\n")
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: libs, trust: .user)

        func invokeAndExpect(_ action: String, args: [Value] = [], expectUndoable: Bool = true) throws -> Value {
            rt.set("lastResult", .null)
            rt.set("lastError", .string(""))
            rt.handle(action, args)
            XCTAssertTrue(waitFor(2.0) { rt.value(of: "lastResult") != .null || rt.value(of: "lastError") != .string("") }, action)
            XCTAssertEqual(rt.value(of: "lastError"), .string(""), action)
            let res = try XCTUnwrap(rt.value(of: "lastResult"), action)
            XCTAssertEqual(recordField(res, "ok"), .bool(true), action)
            XCTAssertEqual(recordField(res, "confirmed"), .bool(true), action)
            if action != "runUndo" {
                XCTAssertEqual(recordField(res, "undoable"), .bool(expectUndoable), action)
            }
            return res
        }

        let sendRes = try invokeAndExpect("runSend")
        XCTAssertEqual(confirmer.proposals.last?.exactPreviewText, "Hello confirmed world")
        XCTAssertEqual(confirmer.proposals.last?.targetTitle, "Design Systems")
        XCTAssertEqual(writes.executed, [.init(operation: .sendText, values: ["peer:2:42", "Hello confirmed world"])])
        let sendUndoToken = try XCTUnwrap(recordField(sendRes, "undoToken")?.asString)
        let undoRes = try invokeAndExpect("runUndo", args: [.string(sendUndoToken)])
        XCTAssertEqual(recordField(undoRes, "status"), .string("undone"))
        XCTAssertEqual(writes.undone, writes.executed)

        rt.set("lastResult", .null)
        rt.set("lastError", .string(""))
        rt.handle("runUndo", [.string(sendUndoToken)])
        XCTAssertTrue(waitFor(1.0) { rt.value(of: "lastError") == .string("ERR_UNDO_UNAVAILABLE") })

        let undoable: [(String, TelegramWriteOperation)] = [
            ("runReply", .reply), ("runReact", .react), ("runDraft", .saveDraft), ("runPin", .pin), ("runUnpin", .unpin),
            ("runFolder", .addToFolder), ("runMute", .mute), ("runUnmute", .unmute), ("runSchedule", .scheduleMessage), ("runPoll", .createPoll),
        ]
        let values: [TelegramWriteOperation: [Value]] = [.saveDraft: ["peer:2:42", "Draft message text"], .addToFolder: [.int(2), "peer:0:9"], .mute: ["peer:2:42", .int(3600)], .scheduleMessage: ["peer:2:42", "Scheduled note", .int(futureTs)]]
        for (action, operation) in undoable {
            let result = try invokeAndExpect(action)
            XCTAssertEqual(writes.executed.last?.operation, operation)
            if operation == .reply { XCTAssertEqual(confirmer.proposals.last?.exactPreviewText, "Replying cleanly") }
            if let expected = values[operation] { XCTAssertEqual(writes.executed.last?.values, expected) }
            _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(result, "undoToken"))])
            XCTAssertEqual(writes.undone.last, writes.executed.last)
        }
        XCTAssertEqual(writes.undone, writes.executed)

        let markReadRes = try invokeAndExpect("runMarkRead", expectUndoable: false)
        XCTAssertEqual(recordField(markReadRes, "undoToken"), .null)
        XCTAssertEqual(writes.executed.last?.operation, .markRead)

        let journalEntries = journal.entries(for: "org.example.writer")
        XCTAssertEqual(journalEntries.count, 24)
        XCTAssertTrue(journalEntries.contains { $0.operation == .sendText && $0.decision == .executed })
        XCTAssertTrue(journalEntries.contains { $0.operation == .undo && $0.decision == .undone })
    }

    func testForwardIsAnUnknownFunction() {
        let source = "import telegram\non go() { try { await telegram.write.forward(\"peer:2:42\", [], \"peer:2:88\") } catch e { } }\nText(\"x\")"
        XCTAssertThrowsError(try LoomCompiler.compile(source, libraries: writeLibraries("p.forward", RecordingWrites(), nil), trust: .user)) { error in
            XCTAssertTrue("\(error)".contains("unknown function telegram.write.forward"), "\(error)")
        }
    }

    func testEventDeliveryStopsWhenFirstCallbackCancelsAllSubscribers() throws {
        let bus = TelegramEventBus()
        var stops: [() -> Void] = []
        var delivered = 0
        for i in 0..<12 {
            let stop = try XCTUnwrap(bus.subscribe(pluginId: "observer.\(i)", kind: .typing) { _ in
                delivered += 1
                stops.forEach { $0() }
            })
            stops.append(stop)
        }
        bus.publish(TelegramEvent(kind: .typing, timestamp: 1, payload: ["kind": "typing"]))
        XCTAssertEqual(delivered, 1)
        XCTAssertEqual(bus.stats.deliveredCount, 1)
        XCTAssertEqual(bus.stats.activeStreams, 0)
    }

    func testVisibilityChangeDuringEventSuppressesRemainingOldValues() throws {
        let bus = TelegramEventBus()
        var changed = false
        var events: [Value] = []
        var stops: [() -> Void] = []
        defer { stops.forEach { $0() } }
        for i in 0..<2 {
            let stop = try XCTUnwrap(bus.subscribe(pluginId: "observer.\(i)", kind: .typing) { value in
                events.append(value)
                if !changed {
                    changed = true
                    bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
                    bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false))
                }
            })
            stops.append(stop)
        }
        let event = TelegramEvent(kind: .typing, timestamp: 1, payload: ["kind": "typing"])
        bus.publish(event)
        XCTAssertEqual(Array(events.dropFirst()), [TelegramReadVisibility.suspended, TelegramReadVisibility.suspended])
        XCTAssertEqual(bus.stats.deliveredCount, 1)
        events.removeAll()
        bus.publish(event)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(Set(events.compactMap { recordField($0, "seq") }), [.int(1), .int(2)])
    }

    func testReopeningVisibilityStopsOutstandingSuspensions() throws {
        let bus = TelegramEventBus()
        var stopped = 0
        var stops: [() -> Void] = []
        defer { stops.forEach { $0() } }
        for i in 0..<2 {
            let stop = try XCTUnwrap(bus.subscribe(pluginId: "observer.\(i)", kind: .typing) { value in
                XCTAssertEqual(value, TelegramReadVisibility.suspended)
                stopped += 1
                bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false))
            })
            stops.append(stop)
        }
        bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
        XCTAssertEqual(stopped, 1)
    }

    func testSharedEventStampsRespectEachLimitAndSequence() throws {
        let bus = TelegramEventBus()
        let event = TelegramEvent(kind: .typing, timestamp: 1, payload: ["kind": "typing"])
        let size = try XCTUnwrap(TelegramValueSizer.estimateBytes(event.payload, limit: 1024))
        var seen: [Int: [Value]] = [:]
        var stops: [() -> Void] = []
        defer { stops.forEach { $0() } }
        for index in 0..<5 {
            let limits = TelegramEventLimits(maxPayloadBytes: index < 2 ? size - 1 : size)
            let stop = try XCTUnwrap(bus.subscribe(pluginId: "observer.\(index)", kind: .typing, limits: limits) { value in
                seen[index, default: []].append(value)
            })
            stops.append(stop)
            if index == 3 { bus.publish(event) }
        }
        bus.publish(event)
        XCTAssertNil(seen[0])
        XCTAssertNil(seen[1])
        XCTAssertEqual(bus.stats.droppedMemoryCapCount, 4)
        XCTAssertEqual(bus.stats.deliveredCount, 5)
        XCTAssertEqual(seen[2], seen[3])
        guard case let .record(first)? = seen[2]?.first, case let .record(second)? = seen[3]?.first else {
            return XCTFail("Expected stamped payloads")
        }
        XCTAssertTrue(first.sameStorage(as: second))
        XCTAssertEqual(seen[2]?.map { recordField($0, "seq") }, [.int(1), .int(2)])
        XCTAssertEqual(seen[4]?.map { recordField($0, "seq") }, [.int(1)])
    }

    func testPendingEventIsDroppedWhenChatBecomesHidden() throws {
        let bus = TelegramEventBus(now: { 0 })
        let limits = TelegramEventLimits(burst: 1, eventsPerSecond: 1)
        let peer = try XCTUnwrap(TelegramReadPeerID("peer:2:42"))
        var received: [Value] = []
        var feed: ((TelegramEvent) -> Void)?
        let stop = try XCTUnwrap(bus.subscribe(
            pluginId: "org.example.visibility", kind: .delete, limits: limits,
            upstream: { sink in
                feed = sink
                return { feed = nil }
            },
            emit: { received.append($0) }
        ))
        let publish = try XCTUnwrap(feed)
        let event = TelegramEvent(kind: .delete, timestamp: 1, peerId: peer,
                                  payload: TelegramEventRecords.delete(timestamp: 1, peerId: peer.string,
                                                                       messageIds: ["message:2:42:0:7"]))
        publish(event)
        publish(event)
        bus.flushPendingForTesting()
        XCTAssertEqual(received.count, 1)
        publish(event)
        bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: [peer.string], isPrivate: false))
        bus.flushPendingForTesting()
        XCTAssertEqual(received.count, 1)
        stop()
        XCTAssertNil(feed)
    }

    func testConfirmationIsSingleUseAndWriteQuotaSpansSessions() throws {
        let writes = RecordingWrites(), journal = TelegramWriteJournal()
        let grant = TelegramWritePermission.messagesWrite
        var grants: Set<TelegramReadPermission> = [grant]
        var confirm: (() -> Void)?
        var time = 0.0
        var visibility = TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false)
        let confirmer = CustomConfirmer { proposal, authority, done in
            let receipt = proposal.approve(hostAuthority: authority)
            confirm = { done(receipt); done(receipt) }
        }
        func broker() -> TelegramWriteBroker {
            TelegramWriteBroker(pluginId: "org.example.confirmation", backend: writes, confirmer: confirmer,
                                journal: journal, limits: TelegramWriteLimits(burst: 1, writesPerSecond: 1),
                                visibility: { visibility }, now: { time })
        }
        let first = broker()
        let second = broker()
        var results: [Result<Value, LoomCallError>] = []
        func send(_ broker: TelegramWriteBroker) {
            let token = LoomCallToken { results.append($0) }
            broker.invoke(.sendText, values: ["peer:2:42", "approved text"], trust: .user, grants: grants,
                          call: LoomCall(trust: .user, token: token, send: { _, _ in }), currentGrants: { grants })
        }
        send(first)
        send(second)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first.flatMap { try? $0.get() })
        confirm?()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(writes.executed.count, 1)

        time += 2
        send(second)
        grants.remove(grant)
        confirm?()
        XCTAssertEqual(writes.executed.count, 1)

        time += 2
        grants.insert(grant)
        send(second)
        visibility = TelegramReadVisibility(hiddenPeerIds: ["peer:2:42"], isPrivate: false)
        confirm?()
        XCTAssertEqual(writes.executed.count, 1)
    }

    func testWriteSecurityPermissionsAdminRateLimitsAndAntiAutoConfirm() throws {
        let sendDocSource = try loomFixture("WriteSecurityPermissionsAdminRateLimitsAndAntiAutoConfirm")

        let writes = RecordingWrites(), approveConfirmer = RecordingConfirmer()
        var isPrivate = false

        let noGrantLibs = writeLibraries("p.nogrant", writes, approveConfirmer, grants: [TelegramReadPermission(rawValue: "messages.read")])
        let noGrantDoc = try LoomCompiler.compile(sendDocSource, libraries: noGrantLibs, trust: .user)
        let noGrantRt = LoomRustSession(document: noGrantDoc, libraries: noGrantLibs, trust: .user)
        noGrantRt.handle("go", [.string("peer:2:42"), .string("blocked")])
        XCTAssertTrue(waitFor(1.0) { noGrantRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })
        XCTAssertTrue(approveConfirmer.proposals.isEmpty)

        let bgLibs = writeLibraries("p.bg", writes, approveConfirmer, isBackground: true)
        let bgRt = LoomRustSession(document: noGrantDoc, libraries: bgLibs, trust: .user)
        bgRt.handle("go", [.string("peer:2:42"), .string("bg blocked")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })
        XCTAssertTrue(approveConfirmer.proposals.isEmpty)

        let nilConfirmerLibs = writeLibraries("p.nil", writes, nil)
        let nilRt = LoomRustSession(document: noGrantDoc, libraries: nilConfirmerLibs, trust: .user)
        nilRt.handle("go", [.string("peer:2:42"), .string("no sheet")])
        XCTAssertTrue(waitFor(1.0) { nilRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })

        let forgedConfirmer = CustomConfirmer { proposal, _, done in
            let wrongAuthority = TelegramWriteHostAuthority()
            done(proposal.approve(hostAuthority: wrongAuthority))
        }
        let forgedLibs = writeLibraries("p.forged", writes, forgedConfirmer)
        let forgedRt = LoomRustSession(document: noGrantDoc, libraries: forgedLibs, trust: .user)
        forgedRt.handle("go", [.string("peer:2:42"), .string("forged")])
        XCTAssertTrue(waitFor(1.0) { forgedRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(forgedRt.value(of: "out"), "status"), .string("cancelled"))
        XCTAssertEqual(recordField(forgedRt.value(of: "out"), "errorCode"), .string("ERR_CONFIRMATION_CANCELLED"))
        XCTAssertTrue(writes.executed.isEmpty)

        let cancelConfirmer = RecordingConfirmer(approve: false)
        let cancelLibs = writeLibraries("p.cancel", writes, cancelConfirmer, limits: TelegramWriteLimits(burst: 5, writesPerSecond: 5, minCooldownAfterCancel: 5.0))
        let cancelRt = LoomRustSession(document: noGrantDoc, libraries: cancelLibs, trust: .user)
        cancelRt.handle("go", [.string("peer:2:42"), .string("cancelled text")])
        XCTAssertTrue(waitFor(1.0) { cancelRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(cancelRt.value(of: "out"), "ok"), .bool(false))
        XCTAssertEqual(recordField(cancelRt.value(of: "out"), "status"), .string("cancelled"))
        cancelRt.handle("go", [.string("peer:2:42"), .string("cooldown test")])
        XCTAssertTrue(waitFor(1.0) { cancelRt.value(of: "errCode") == .string("ERR_RATE_LIMITED") })

        let nonAdminConfirmer = RecordingConfirmer()
        let nonAdminLibs = writeLibraries("p.pin", RecordingWrites(admins: []), nonAdminConfirmer)
        let nonAdminRt = LoomRustSession(document: noGrantDoc, libraries: nonAdminLibs, trust: .user)
        nonAdminRt.handle("tryPin", [.string("peer:2:42"), .string("message:2:42:0:7")])
        XCTAssertTrue(waitFor(1.0) { nonAdminRt.value(of: "errCode") == .string("ERR_ADMIN_REQUIRED") })
        XCTAssertTrue(nonAdminConfirmer.proposals.isEmpty)

        let hiddenLibs = writeLibraries("p.hidden", writes, approveConfirmer, visibility: { TelegramReadVisibility(hiddenPeerIds: ["peer:0:777"], isPrivate: isPrivate) })
        let hiddenRt = LoomRustSession(document: noGrantDoc, libraries: hiddenLibs, trust: .user)
        hiddenRt.handle("go", [.string("peer:0:777"), .string("hidden")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_HIDDEN_PEER") })

        hiddenRt.handle("go", [.string("peer:3:99"), .string("secret")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_INVALID_ARGUMENTS") || hiddenRt.value(of: "errCode") == .string("ERR_SECRET_CHAT_FORBIDDEN") })

        isPrivate = true
        hiddenRt.handle("go", [.string("peer:2:42"), .string("private space")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_PRIVATE_SPACE_SUSPENDED") })
        XCTAssertTrue(writes.executed.isEmpty)

        let tightLibs = writeLibraries("p.tight", writes, approveConfirmer, limits: TelegramWriteLimits(burst: 1, writesPerSecond: 0.01, minCooldownAfterCancel: 0, maxPendingConfirmations: 1))
        let tightRt = LoomRustSession(document: noGrantDoc, libraries: tightLibs, trust: .user)
        tightRt.handle("go", [.string("peer:2:42"), .string("first")])
        XCTAssertTrue(waitFor(1.0) { tightRt.value(of: "out") != .null })
        tightRt.handle("go", [.string("peer:2:42"), .string("second")])
        XCTAssertTrue(waitFor(1.0) { tightRt.value(of: "errCode") == .string("ERR_RATE_LIMITED") })
    }

    func testRankedSearchMatchesCanonicalSubstringsAndCountsEmptyDocumentsForScoring() throws {
        for (text, query) in [("BLOOM", "loom"), ("\r\nBLOOM\u{0}", "loo"), ("xcafe\u{301}", "café"),
                              ("xcafé", "cafe\u{301}"), ("xÅ", "å"), ("xI\u{307}", "İ")] {
            let docs = [
                TelegramSearchDocument(peerId: "peer:2:1", chatTitle: "", messageId: "1", text: text, timestamp: 0, messageValue: .int(1)),
                TelegramSearchDocument(peerId: "peer:2:1", chatTitle: "", messageId: "2", text: "", timestamp: 30 * 86_400, messageValue: .int(2))
            ]
            let page = TelegramRankedSearchEngine.searchSync(query: query, documents: docs)
            XCTAssertEqual(recordField(page, "totalScanned"), .int(2))
            let hits = try XCTUnwrap(recordField(page, "items")?.asList)
            XCTAssertEqual(hits.compactMap { recordField($0, "message") }, [1], text)
            XCTAssertEqual(hits.compactMap { recordField($0, "score") }, [3.443], text)
            let punctuated = TelegramRankedSearchEngine.searchSync(query: query + "!", documents: docs)
            let partial = try XCTUnwrap(recordField(punctuated, "items")?.asList)
            XCTAssertEqual(partial.compactMap { recordField($0, "score") }, [0.943], text)
        }
    }

    func testRankedWordSearchCountsWholeWordsAndOverlappingSubstringsSeparately() throws {
        let texts = ["AbAc ABAC", "ABABAC", "abaC-abAc_Abac", "ab-aC", "aBaCabaC", "ABAC1!\r\nabaC",
                     "abac😀é", "aBac", "Abac\u{0}abac", "汉字"]
        var projections = 0
        let docs = texts.enumerated().map { index, text in
            TelegramSearchDocument(peerId: "peer:2:1", chatTitle: "", messageId: String(index), text: text, timestamp: 10,
                                   projectMessage: {
                                       projections += 1
                                       return .int(index)
                                   })
        }
        let miss = TelegramRankedSearchEngine.searchSync(query: "abaca1", documents: docs)
        XCTAssertEqual(recordField(miss, "items"), .list([]))
        XCTAssertEqual(recordField(miss, "totalScanned"), .int(texts.count))
        XCTAssertEqual(projections, 0)
        let page = TelegramRankedSearchEngine.searchSync(query: "ABac", documents: docs)
        let hits = try XCTUnwrap(recordField(page, "items")?.asList)
        XCTAssertEqual(hits.compactMap { recordField($0, "message") }, [2, 8, 0, 7, 4, 1, 6, 5])
        XCTAssertEqual(hits.compactMap { recordField($0, "score") }, [3.351, 3.341, 3.341, 3.313, 3.313, 3.313, 3.244, 3.244])
        XCTAssertEqual(projections, hits.count)
    }

    private func searchDocs(_ texts: [String], peerId: String = "peer:2:1", chatTitle: String = "", timestamp: Int = 10) -> [TelegramSearchDocument] {
        texts.enumerated().map { TelegramSearchDocument(peerId: peerId, chatTitle: chatTitle, messageId: String($0.offset), text: $0.element, timestamp: timestamp, messageValue: .int($0.offset)) }
    }

    func testRankedSingleWordQueriesKeepCaseDigitsWhitespaceAndWordBoundaries() throws {
        let documents = ["A10 a10", "A10B", "a 10", "a10!", "ZA10", "42", "x42", "42.0", "a_10", "É10"].enumerated().map {
            TelegramSearchDocument(peerId: "peer:0:1", chatTitle: "Inbox", messageId: String($0.offset), text: $0.element, timestamp: $0.offset, messageValue: .int($0.offset))
        }
        func hits(_ query: String) throws -> [Value] {
            let result = TelegramRankedSearchEngine.searchSync(query: query, documents: documents)
            XCTAssertEqual(recordField(result, "query"), .string(query))
            return try XCTUnwrap(recordField(result, "items")?.asList)
        }
        for query in ["A10", "42", "a", "A10B", "x42", "É10", "a_10", "a-10", "a 10", ""] {
            XCTAssertEqual(try hits(query), try hits(" \t" + query.lowercased() + "\n"), query)
        }
        XCTAssertEqual(Set(try hits("A10").compactMap { recordField($0, "message")?.asInt }), [0, 1, 3, 4])
        XCTAssertEqual(Set(try hits("42").compactMap { recordField($0, "message")?.asInt }), [5, 6, 7])
    }

    func testRankedReadIdsKeepLexicalTiesAcrossPageBoundaries() throws {
        let ids = [11, 2, 10, 1, 9, 20, 3, 0]
        var projected: [Value] = []
        let documents = ids.map { number in
            let id = TelegramReadMessageID(validatingPeerNamespace: 0, peerId: 1, namespace: 0, id: Int32(number))
            return TelegramSearchDocument(peerId: "peer:0:1", chatTitle: "Chat", readId: id, text: "match", timestamp: 1) { value in
                projected.append(value)
                return value
            }
        }
        XCTAssertEqual(documents.last?.messageId, "")
        let expected = [9, 3, 20, 2, 11, 10, 1, 0].map { $0 == 0 ? Value.null : .string("message:0:1:0:\($0)") }
        for offset in [0, 3, 6, 8] {
            projected.removeAll()
            let page = TelegramRankedSearchEngine.searchSync(query: "match", documents: documents, count: 3, offset: offset)
            let rows = try XCTUnwrap(recordField(page, "items")?.asList)
            let values = Array(expected.dropFirst(offset).prefix(3))
            XCTAssertEqual(projected, values)
            XCTAssertEqual(rows.compactMap { recordField($0, "message") }, values)
        }
    }

    func testRankedPagePreservesTitlesAndLimitsMessageProjectionToTheRequestedSlice() throws {
        var projected: [Int] = []
        let titles = ["ABABABAC ROAD", "Road", "Ababac ROAD", "Å Road", "ababac-roads"]
        let documents = titles.enumerated().map { index, title in
            TelegramSearchDocument(peerId: "peer:2:\(index + 1)", chatTitle: title, messageId: String(index),
                                   text: "ababac road", timestamp: 10, projectMessage: {
                                       projected.append(index)
                                       return .int(index)
                                   })
        }
        let page = TelegramRankedSearchEngine.searchSync(query: "Ababac road", documents: documents, count: 1, offset: 1)
        let rows = try XCTUnwrap(recordField(page, "items")?.asList)
        XCTAssertEqual(projected, [0])
        XCTAssertEqual(recordField(page, "query"), "Ababac road")
        XCTAssertEqual(recordField(page, "totalScanned"), 5)
        XCTAssertEqual(recordField(page, "truncated"), false)
        XCTAssertEqual(recordField(page, "nextCursor"), "r:2")
        XCTAssertEqual(rows, [["chatTitle": "ABABABAC ROAD", "matchedTerms": ["ababac", "road"], "message": 0,
                               "peerId": "peer:2:1", "score": 5.174, "snippet": "ababac road"]])
    }

    func testRankedTitleBonusFollowsTitleChangesWithinOnePeer() throws {
        let titles = ["Cafe\u{301} Club", "Cafe\u{301} Club", "Club", "Club", "CAFÉ", "CAFÉ"]
        let documents = titles.enumerated().map { index, title in
            TelegramSearchDocument(peerId: "peer:2:1", chatTitle: title, messageId: String(index),
                                   text: "xcafé", timestamp: 42, messageValue: .int(index))
        }
        let page = TelegramRankedSearchEngine.searchSync(query: "Café", documents: documents)
        let rows = try XCTUnwrap(recordField(page, "items")?.asList)
        XCTAssertEqual(rows.compactMap { recordField($0, "message") }, [5, 4, 1, 0, 3, 2])
        XCTAssertEqual(rows.compactMap { recordField($0, "score") }, [3.574, 3.574, 3.574, 3.574, 3.074, 3.074])
    }

    func testRankedASCIISnippetsFollowTheFirstSubstringAcrossLineBreaks() throws {
        let queries = ["aBaC", "abac report", "abac!", "report abac"]
        let suffix = " REPORT " + String(repeating: "abac\r\n", count: 60)
        let texts = ["", String(repeating: "\r\n", count: 40), String(repeating: "A\r\n", count: 32),
                     String(repeating: "Report 123 ", count: 200), String(repeating: "xyz\u{0}", count: 150)]
            .map { $0 + "aBAbaC\r\n" + suffix }
        let docs = searchDocs(texts, timestamp: 1)
        for query in queries {
            let page = TelegramRankedSearchEngine.searchSync(query: query, documents: docs)
            let hits = try XCTUnwrap(recordField(page, "items")?.asList)
            XCTAssertEqual(hits.count, texts.count)
            for hit in hits {
                let index = try XCTUnwrap(recordField(hit, "message")?.asInt)
                let text = texts[index]
                let first = try XCTUnwrap(text.lowercased().range(of: "abac"))
                let start = max(0, text.distance(from: text.startIndex, to: first.lowerBound) - 40)
                let expected = (start > 0 ? "…" : "") + String(text.dropFirst(start).prefix(140)) + "…"
                XCTAssertEqual(recordField(hit, "snippet"), .string(expected))
            }
        }
    }

    func testRankedSnippetsPreserveGraphemesAndEllipsesAtTheWindowEdges() throws {
        let cluster = "🏳️‍🌈e\u{301}\r\n"
        for (before, after) in [(0, 136), (0, 137), (40, 97), (41, 96), (41, 97), (140, 250), (500, 0)] {
            let left = String(String(repeating: cluster, count: before).prefix(before))
            let right = String(String(repeating: cluster, count: after).prefix(after))
            let text = left + "CAFÉ" + right
            let document = TelegramSearchDocument(peerId: "peer:2:1", chatTitle: "", messageId: "1",
                                                  text: text, timestamp: 42, messageValue: .int(1))
            let page = TelegramRankedSearchEngine.searchSync(query: "cafe\u{301}", documents: [document])
            let rows = try XCTUnwrap(recordField(page, "items")?.asList)
            let start = max(0, before - 40)
            let window = String(text.dropFirst(start).prefix(140))
            let expected = (start > 0 ? "…" : "") + window + (start + 140 < text.count ? "…" : "")
            XCTAssertEqual(recordField(rows.first, "snippet"), .string(expected))
        }
    }

    func testRankedSnippetsKeepFirstCanonicalMatchAfterCaseExpansion() throws {
        let prefix = String(repeating: "İx👩🏽‍💻e\u{301}\r\n", count: 32)
        let suffix = String(repeating: "🍐", count: 160)
        let texts = ["CAFÉ " + suffix, prefix + "xcafe\u{301} " + suffix + "CAFÉ", prefix + "CAFÉ"]
        let documents = searchDocs(texts)
        for query in ["café", "CAFE\u{301}", "café!", "café fruit"] {
            let page = TelegramRankedSearchEngine.searchSync(query: query, documents: documents)
            let hits = try XCTUnwrap(recordField(page, "items")?.asList)
            XCTAssertEqual(hits.count, texts.count)
            for hit in hits {
                let index = try XCTUnwrap(recordField(hit, "message")?.asInt)
                let text = texts[index]
                let lower = text.lowercased()
                let range = try XCTUnwrap(lower.range(of: "café"))
                let start = max(0, lower.distance(from: lower.startIndex, to: range.lowerBound) - 40)
                let expected = (start > 0 ? "…" : "") + String(text.dropFirst(start).prefix(140)) + (text.count > start + 140 ? "…" : "")
                XCTAssertEqual(recordField(hit, "snippet"), .string(expected))
            }
        }
    }

    func testRankedPhrasesKeepExactFrequencyPartialTermsAndPunctuation() throws {
        let texts = ["LOOM release plan", "Loom LOOM release", "abloom releases", "loom-plan",
                     "Release, LOOM plan", "loom loom loom", "release", "", "📝 Loom release plan"]
        let documents = searchDocs(texts, timestamp: 42)
        for query in ["loom release", "loom release plan", "loom-plan", "loom loom", "LOOM!", "release, LOOM plan", "absent term"] {
            let page = TelegramRankedSearchEngine.searchSync(query: query, documents: documents)
            let hits = try XCTUnwrap(recordField(page, "items")?.asList)
            let terms = Set(query.unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map { String($0).lowercased() })
            let expected = texts.map { text in terms.filter { text.lowercased().contains($0) }.sorted() }
            XCTAssertEqual(recordField(page, "totalScanned"), .int(texts.count))
            XCTAssertEqual(hits.count, expected.filter { !$0.isEmpty }.count)
            for hit in hits {
                let index = try XCTUnwrap(recordField(hit, "message")?.asInt)
                XCTAssertEqual(recordField(hit, "matchedTerms"), .list(expected[index].map(Value.string)))
            }
            if query == "loom release" {
                XCTAssertEqual(hits.compactMap { recordField($0, "message") }, [2, 1, 8, 0, 4, 6, 5, 3])
                XCTAssertEqual(hits.compactMap { recordField($0, "score") }, [5.282, 5.273, 5.164, 5.164, 2.664, 1.071, 0.933, 0.813])
            }
        }
    }

    func testRankedSearchScoresTermFrequencySubstringsTiesAndPageSnippets() throws {
        let long = String(repeating: "x", count: 70) + " Loom " + String(repeating: "z", count: 150)
        let texts = ["loom loom PLANNING", "Bloom plan", "skipped", long, "Loom plan", "Bloom plan"]
        let documents = texts.enumerated().map { i, text in
            TelegramSearchDocument(peerId: "peer:2:1", chatTitle: i == 4 ? "Loom plan" : "Reviews",
                                   messageId: String(i), text: text, timestamp: 1_700_000_000,
                                   mediaKinds: i % 2 == 0 ? ["photo"] : [], messageValue: .int(i))
        }
        func page(_ offset: Int, filter: String = "all") -> Value {
            TelegramRankedSearchEngine.searchSync(query: "loom plan", documents: documents, filter: filter, count: 3, offset: offset)
        }
        let first = page(0)
        XCTAssertEqual(recordField(first, "totalScanned"), .int(6))
        XCTAssertEqual(recordField(first, "nextCursor"), .string("r:3"))
        let top = try XCTUnwrap(recordField(first, "items")?.asList)
        XCTAssertEqual(top.compactMap { recordField($0, "message") }, [4, 5, 1])
        XCTAssertEqual(top.compactMap { recordField($0, "score") }, [5.733, 5.233, 5.233])
        let second = page(3)
        XCTAssertEqual(recordField(second, "nextCursor"), .null)
        let rest = try XCTUnwrap(recordField(second, "items")?.asList)
        XCTAssertEqual(rest.compactMap { recordField($0, "message") }, [0, 3])
        XCTAssertEqual(rest.compactMap { recordField($0, "score") }, [5.211, 0.719])
        XCTAssertEqual(recordField(rest.first, "matchedTerms"), ["loom", "plan"])
        XCTAssertEqual(recordField(rest.last, "matchedTerms"), ["loom"])
        XCTAssertEqual(recordField(rest.last, "snippet"), .string("…" + String(long.dropFirst(31).prefix(140)) + "…"))
        let photos = try XCTUnwrap(recordField(page(0, filter: "photos"), "items")?.asList)
        XCTAssertEqual(photos.compactMap { recordField($0, "message") }, [4, 0])
        XCTAssertEqual(photos.compactMap { recordField($0, "score") }, [6.024, 5.546])
    }

    func testMessageStatsCutOffTiesByKeyAndKeepFirstSenderTitle() throws {
        var rows: [TelegramAnalyticsSample] = []
        var counts: [String: Int] = [:]
        for i in (0..<801).reversed() {
            let key = "écho\(i)"
            let count = 1 + i % 4
            counts[key] = count
            for j in 0..<count {
                rows.append(TelegramAnalyticsSample(authorId: key,
                                                    authorTitle: j == 0 ? key : "Later", text: key.uppercased(), timestamp: j))
            }
        }
        let ordered = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        for limit in [0, 17, 50, 51] {
            let stats = TelegramMessageAnalyticsEngine.computeSync(peerId: "peer:2:42", samples: rows, maxMessages: 5000, topWordsLimit: limit)
            let words = try XCTUnwrap(recordField(stats, "topWords")?.asList)
            XCTAssertEqual(words, ordered.prefix(min(50, max(1, limit))).map { .record(["word": .string($0.key), "count": .int($0.value)]) })
            let senders = try XCTUnwrap(recordField(stats, "countsBySender")?.asList)
            XCTAssertEqual(senders.count, 50)
            for (sender, expected) in zip(senders, ordered) {
                XCTAssertEqual(recordField(sender, "peerId"), .string(expected.key))
                XCTAssertEqual(recordField(sender, "title"), .string(expected.key))
                XCTAssertEqual(recordField(sender, "count"), .int(expected.value))
                XCTAssertEqual(recordField(sender, "share"), .double(Double(expected.value) / Double(rows.count)))
            }
        }
    }

    func testMessageStatsKeepUTCCountsWordTiesAndLatest180Days() {
        func sample(_ stamp: Int, _ text: String) -> TelegramAnalyticsSample {
            TelegramAnalyticsSample(authorId: nil, authorTitle: "", text: text, timestamp: stamp)
        }
        let rows = [sample(0, "Zulu the Écho"), sample(-1, "ÉCHO zulu!"), sample(86_399, "📝 for it"),
                    sample(-86_400, "one"), sample(951_782_400, "Leap"), sample(951_782_401, "excluded")]
        let stats = TelegramMessageAnalyticsEngine.computeSync(peerId: "peer:2:42", samples: rows, to: 951_782_400, topWordsLimit: 2)
        XCTAssertEqual(recordField(stats, "countsByDay"), [
            ["date": "1969-12-31", "count": 2], ["date": "1970-01-01", "count": 2], ["date": "2000-02-29", "count": 1]
        ])
        XCTAssertEqual(recordField(stats, "topWords"), [["word": "zulu", "count": 2], ["word": "écho", "count": 2]])
        XCTAssertEqual(recordField(stats, "totalWords"), .int(9))
        let days = (0...180).reversed().map { sample($0 * 86_400, "") }
        let history = TelegramMessageAnalyticsEngine.computeSync(peerId: "peer:2:42", samples: days)
        let counts = recordField(history, "countsByDay")?.asList
        XCTAssertEqual(counts?.count, 180)
        XCTAssertEqual(counts?.first, ["date": "1970-01-02", "count": 1])
        XCTAssertEqual(counts?.last, ["date": "1970-06-30", "count": 1])
    }

    func testPowerQueriesAnalyticsRankedSearchThreadsAndInsights() throws {
        let samples = (0..<600).map { index in
            TelegramAnalyticsSample(authorId: index % 2 == 0 ? "peer:0:9" : "peer:0:12", authorTitle: index % 2 == 0 ? "Avery Chen" : "Sam Patel",
                                    text: "Release note \(index)", timestamp: 1_795_000_000 + index * 60, mediaKinds: index % 5 == 0 ? ["photo"] : [])
        }
        let statsValue = TelegramMessageAnalyticsEngine.computeSync(peerId: "peer:2:42", samples: samples, maxMessages: 250, topWordsLimit: 10)
        XCTAssertEqual(recordField(statsValue, "scannedCount"), .int(250))
        XCTAssertEqual(recordField(statsValue, "truncated"), .bool(true))
        XCTAssertGreaterThan(recordField(statsValue, "countsByDay")?.asList?.count ?? 0, 0)
        XCTAssertGreaterThan(recordField(statsValue, "countsByHour")?.asList?.count ?? 0, 0)
        XCTAssertEqual(recordField(statsValue, "countsBySender")?.asList?.count, 2)
        XCTAssertLessThanOrEqual(recordField(statsValue, "topWords")?.asList?.count ?? 0, 10)
        if case let .record(media)? = recordField(statsValue, "mediaBreakdown") {
            XCTAssertGreaterThan(media.count, 0)
        } else {
            XCTFail("Expected mediaBreakdown record")
        }

        let libs = TelegramReadLibrary.make(backend: TelegramReadMockBackend(), grants: Set(TelegramReadSource.allCases.map(\.permission)))
        let docSource = try loomFixture("PowerQueriesAnalyticsRankedSearchThreadsAndInsights")
        let doc = try LoomCompiler.compile(docSource, libraries: libs, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        XCTAssertTrue(waitFor(2.0) { rt.value(of: "stats") != .null && rt.value(of: "ranked") != .null })
        _ = rt.flush()

        XCTAssertEqual(recordField(rt.value(of: "stats"), "scannedCount"), .int(3))
        let rankedHits = recordField(rt.value(of: "ranked"), "items")?.asList ?? []
        XCTAssertGreaterThanOrEqual(rankedHits.count, 1)
        XCTAssertEqual(recordField(recordField(rankedHits.first, "message"), "id"), .string("message:2:42:0:7"))
        XCTAssertEqual(recordField(rt.value(of: "ctx"), "before")?.asList?.count, 1)
        XCTAssertEqual(recordField(rt.value(of: "ctx"), "after")?.asList?.count, 1)
        XCTAssertEqual(recordField(rt.value(of: "tree"), "totalNodes"), .int(3))
        XCTAssertEqual(recordField(rt.value(of: "tree"), "maxDepthReached"), .int(2))
        XCTAssertGreaterThanOrEqual(recordField(rt.value(of: "reactors"), "totalCount")?.asInt ?? 0, 1)
        XCTAssertEqual(recordField(rt.value(of: "receipts"), "available"), .bool(true))
        XCTAssertGreaterThanOrEqual(recordField(rt.value(of: "previews"), "items")?.asList?.count ?? 0, 1)
        XCTAssertGreaterThanOrEqual(recordField(rt.value(of: "sim"), "commonChatCount")?.asInt ?? 0, 1)
        XCTAssertEqual(recordField(rt.value(of: "names"), "primaryUsername"), .string("design_loom"))
        XCTAssertEqual(recordField(rt.value(of: "collectible"), "currency"), .string("USD"))
        XCTAssertEqual(recordField(rt.value(of: "boosts"), "boostLevel"), .int(5))
        XCTAssertEqual(recordField(rt.value(of: "translated"), "toLang"), .string("es"))
        XCTAssertEqual(recordField(rt.value(of: "summarized"), "available"), .bool(true))
        XCTAssertGreaterThanOrEqual(recordField(rt.value(of: "windowPage"), "items")?.asList?.count ?? 0, 1)

        let cyclicInputs = [
            TelegramThreadTreeBuilder.NodeInput(messageId: "m1", replyToMessageId: "m2", timestamp: 1, value: .record(["id": .string("m1")])),
            TelegramThreadTreeBuilder.NodeInput(messageId: "m2", replyToMessageId: "m1", timestamp: 2, value: .record(["id": .string("m2")])),
        ]
        let cycleTree = TelegramThreadTreeBuilder.build(peerId: "peer:2:42", rootMessageId: "m1", messages: cyclicInputs, maxDepth: 8, maxNodes: 50)
        XCTAssertEqual(recordField(cycleTree, "totalNodes"), .int(2))

        let visibility = TelegramReadVisibility(hiddenPeerIds: ["peer:2:88"], isPrivate: false)
        var redactedSim: Value?
        let simArgs = try XCTUnwrap(TelegramReadArguments(TelegramReadSource.profileSimilarity.parameters, [.string("peer:2:42")]))
        _ = visibility.start(.profileSimilarity, arguments: simArgs, emit: { redactedSim = $0 }, complete: {}) { _, emit, complete in
            emit(rt.value(of: "sim") ?? .null)
            complete()
            return {}
        }
        XCTAssertEqual(recordField(redactedSim, "commonChatCount"), .null)
    }

    func testPerformanceSharedHubListsPaginationAndMemoryCaps() throws {
        let backend = TenKDirectBackend(count: 20)
        let hub = TelegramSharedSubscriptionHub()
        let raw: [Value] = ["peer:2:42", 20]
        let arguments = try XCTUnwrap(TelegramReadArguments(TelegramReadSource.chatsLastMessages.parameters, raw))
        var lists = Array(repeating: [Value](), count: 10)
        var cancels: [() -> Void] = []
        for i in 0..<10 {
            cancels.append(hub.subscribe(source: .chatsLastMessages, rawArgs: raw, arguments: arguments, backend: backend,
                                         onSnapshot: { lists[i] = $0.asList ?? [] }, onComplete: {}))
        }
        XCTAssertEqual(backend.starts, 1)
        XCTAssertEqual(hub.metrics.activeUpstreamCount, 1)
        XCTAssertEqual(hub.metrics.activeSubscriberCount, 10)
        XCTAssertEqual(hub.metrics.dedupeHits, 9)

        let id: Value = "message:2:42:0:999", messages = backend.messages
        func message(_ text: String) -> Value {
            TelegramReadRecords.message(id: id, peerId: "peer:2:42", text: text, timestamp: 1_795_500_000, isIncoming: true, isRead: false)
        }
        backend.pushSnapshot([message("Incremental insert!")] + messages)
        backend.pushSnapshot([message("Incremental patched!")] + messages)
        for list in lists {
            let first = list.first
            XCTAssertEqual(recordField(first, "id"), .string("message:2:42:0:999"))
            XCTAssertEqual(recordField(first, "text"), .string("Incremental patched!"))
        }
        backend.pushSnapshot(messages[..<2] + [message("Incremental patched!")] + messages[2...])
        backend.pushSnapshot(messages)
        for list in lists {
            let ids = list.compactMap { recordField($0, "id")?.asString }
            XCTAssertFalse(ids.contains("message:2:42:0:999"))
        }

        for i in 0..<9 { cancels[i]() }
        XCTAssertEqual(hub.metrics.activeUpstreamCount, 1)
        cancels[9]()
        XCTAssertEqual(hub.metrics.activeUpstreamCount, 0)

        var exceededError: TelegramAPIError?
        let tracker = TelegramPluginMemoryTracker(maxPayloadBytes: 4 * 1024, maxRetainedBytes: 6 * 1024)
        tracker.onExceeded = { exceededError = $0 }
        let slotA = UUID()
        let slotB = UUID()
        XCTAssertTrue(tracker.admit(slotId: slotA, value: .string(String(repeating: "a", count: 3 * 1024))))
        XCTAssertFalse(tracker.admit(slotId: slotB, value: .string(String(repeating: "b", count: 5 * 1024))))
        XCTAssertEqual(exceededError?.code, .memoryCapExceeded)
        XCTAssertFalse(tracker.admit(slotId: slotB, value: .string(String(repeating: "c", count: 3500))))
        tracker.release(slotId: slotA)
        XCTAssertTrue(tracker.admit(slotId: slotB, value: .string(String(repeating: "c", count: 3500))))
    }

    func testSharedReadCancellationInsideDeliverySkipsRemainingCallbacks() throws {
        for mode in ["emptied", "edited"] {
            let backend = TenKDirectBackend(count: 0)
            let hub = TelegramSharedSubscriptionHub()
            let arguments = try XCTUnwrap(TelegramReadArguments([], []))
            var cancellations: [() -> Void] = []
            var callbacks = 0
            var armed = false
            func receive() {
                guard armed else { return }
                callbacks += 1
                for cancel in cancellations { cancel() }
            }
            for _ in 0..<2 {
                cancellations.append(hub.subscribe(
                    source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                    onSnapshot: { _ in receive() }, onComplete: {}
                ))
            }
            backend.pushSnapshot([["id": 1], ["id": 2]])
            let before = hub.metrics
            armed = true
            backend.pushSnapshot(mode == "emptied" ? [] : [["id": 1], ["id": 2, "name": "new"]])
            XCTAssertEqual(callbacks, 1, mode)
            XCTAssertEqual(hub.metrics.activeUpstreamCount, 0, mode)
            XCTAssertEqual(hub.metrics.activeSubscriberCount, 0, mode)
            XCTAssertEqual(hub.metrics.fullSnapshotsDelivered - before.fullSnapshotsDelivered, 1, mode)
        }
    }

    func testLateSharedSubscriberGetsTheLatestList() throws {
        let backend = TenKDirectBackend(count: 0)
        let hub = TelegramSharedSubscriptionHub()
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        var last: Value?
        var received = 0
        func subscribe() -> () -> Void {
            hub.subscribe(source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                          onSnapshot: { last = $0; received += 1 }, onComplete: {})
        }
        let cancel = subscribe()
        defer { cancel() }
        for i in 1...300 { backend.pushSnapshot([["id": 1, "n": .int(i)], ["id": 2]]) }
        XCTAssertEqual(received, 301)
        backend.pushSnapshot([["id": 1, "n": 300], ["id": 3]])
        let stop = subscribe()
        XCTAssertEqual(last, [["id": 1, "n": 300], ["id": 3]])
        stop()
        backend.pushPage(["items": [["id": 4, "n": 2]], "extra": [["id": 5], ["id": 7]], "cursor": "x"])
        let stopPage = subscribe()
        XCTAssertEqual(last, ["items": [["id": 4, "n": 2]], "extra": [["id": 5], ["id": 7]], "cursor": "x"])
        stopPage()
    }

    func testDeveloperErgonomicsCatalogAutocompleteErrorCodesAndFixtures() throws {
        let declarations = LoomLibraries([TelegramReadLibrary.declaration])
        for source in TelegramReadSource.allCases {
            XCTAssertFalse(source.summary.isEmpty, source.rawValue)
            XCTAssertFalse(source.resultType.isEmpty, source.rawValue)
            XCTAssertNoThrow(try LoomCompiler.compile("import telegram\n\(source.exampleSnippet)\nVStack { }",
                                                      libraries: declarations, trust: .app), source.rawValue)
            let named = source.parameters.dropLast(source.parameters.reversed().prefix(while: \.omittable).count)
            XCTAssertNotNil(TelegramReadArguments(validating: source, values: named.map { TelegramAPICatalog.sampleArgument($0.kind) }), source.rawValue)
        }

        var completionData = LoomCompletionData()
        completionData.libraries = [TelegramReadLibrary.declaration]
        let writeSource = "import telegram\nButton(\"x\") { telegram.write."
        let writeCompletions = LoomCompletion.complete(writeSource, cursor: writeSource.utf8.count, data: completionData).items
        XCTAssertEqual(writeCompletions.count, TelegramWriteOperation.allCases.count)
        XCTAssertTrue(writeCompletions.contains { $0.label == "sendText" && $0.kind == .async && !$0.summary.isEmpty })

        let eventSource = "import telegram\nstate e = nil from telegram.events."
        let eventCompletions = LoomCompletion.complete(eventSource, cursor: eventSource.utf8.count, data: completionData).items
        XCTAssertEqual(eventCompletions.count, 9)
        XCTAssertTrue(eventCompletions.contains { $0.label == "onNewMessage" })

        let sigSource = "import telegram\nButton(\"x\") { await telegram.write.sendText(\"peer:2:42\", "
        let sig = LoomCompletion.signatureHelp(sigSource, cursor: sigSource.utf16.count, data: completionData)?.signature
        XCTAssertTrue(sig?.contains("telegram.write.sendText") == true)
        XCTAssertTrue(sig?.contains("text") == true)
    }

    func testScopedWriteGrantsAndScheduledMutePolicy() throws {
        let writes = RecordingWrites(), confirmer = RecordingConfirmer()
        let writeLimits = TelegramWriteLimits(burst: 20, writesPerSecond: 20, minCooldownAfterCancel: 0)
        let source = try loomFixture("ScopedWriteGrantsAndScheduledMutePolicy")

        let draftLibs = writeLibraries("p.draft", writes, confirmer, grants: [TelegramWritePermission.draftsWrite], limits: writeLimits)
        let doc = try LoomCompiler.compile(source, libraries: draftLibs, trust: .user)
        let draftRt = LoomRustSession(document: doc, libraries: draftLibs, trust: .user)
        draftRt.handle("doDraft")
        XCTAssertTrue(waitFor(1.0) { draftRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(draftRt.value(of: "out"), "ok"), .bool(true))
        XCTAssertEqual(writes.executed, [.init(operation: .saveDraft, values: ["peer:2:42", "Narrow draft"])])
        draftRt.handle("doSend")
        XCTAssertTrue(waitFor(1.0) { draftRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })

        let markLibs = writeLibraries("p.mark", writes, confirmer, grants: [TelegramWritePermission.messagesMarkRead], limits: writeLimits)
        let markRt = LoomRustSession(document: doc, libraries: markLibs, trust: .user)
        markRt.handle("doMarkRead")
        XCTAssertTrue(waitFor(1.0) { markRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(markRt.value(of: "out"), "ok"), .bool(true))
        markRt.handle("doSend")
        XCTAssertTrue(waitFor(1.0) { markRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })

        let scheduledWrites = RecordingWrites()
        let bgLibs = writeLibraries(
            "p.focus", scheduledWrites, nil,
            grants: [TelegramWritePermission.chatsMuteScheduled],
            limits: writeLimits,
            isBackground: true,
            scheduledMutePolicy: { peer, op, _ in
                peer.string == "peer:2:42" && (op == .mute || op == .unmute)
            }
        )
        let bgRt = LoomRustSession(document: doc, libraries: bgLibs, trust: .user)
        bgRt.handle("doMute", [.string("peer:2:42")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })

        bgRt.handle("doMute", [.string("peer:2:88")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_REQUIRED") })

        bgRt.handle("doMute", [.string("peer:0:777")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_HIDDEN_PEER") })
        XCTAssertTrue(scheduledWrites.executed.isEmpty)
    }

    func testAsyncReadOverloadsFanOutAIRateLimitAndStructuredReadErrors() throws {
        var fakeTime: TimeInterval = 1_000
        let libs = TelegramReadLibrary.make(
            backend: TelegramReadMockBackend(),
            pluginId: "p.async",
            grants: [
                TelegramReadPermission(rawValue: "messages.read"),
                TelegramReadPermission(rawValue: "stars.read"),
                TelegramReadPermission(rawValue: "gifts.read"),
            ],
            limits: TelegramReadLimits(concurrent: 8, burst: 20, startsPerSecond: 20),
            now: { fakeTime }
        )
        let source = try loomFixture("AsyncReadOverloadsFanOutAIRateLimitAndStructuredReadErrors")
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        _ = rt.flush()

        let replies = recordField(rt.value(of: "unseenReplies"), "items")?.asList ?? []
        XCTAssertFalse(replies.isEmpty)
        let msgs = rt.value(of: "msgs")?.asList ?? []
        let msg7 = msgs.first { recordField($0, "id") == .string("message:2:42:0:7") }
        XCTAssertEqual(recordField(recordField(msg7, "webPage"), "siteName"), .string("Telegram Blog"))
        XCTAssertEqual(recordField(msg7, "entities")?.asList?.count, 1)
        let msg6 = msgs.first { recordField($0, "id") == .string("message:2:42:0:6") }
        XCTAssertEqual(recordField(msg6, "replyToAuthorId"), .string("peer:0:9"))

        let gifts = rt.value(of: "catalog")?.asList ?? []
        let plush = gifts.first { recordField($0, "id") == .string("9001") }
        XCTAssertEqual(recordField(plush, "stars"), .int(500))
        XCTAssertEqual(recordField(plush, "convertStars"), .int(425))
        XCTAssertEqual(recordField(plush, "soldOut"), .bool(true))

        rt.handle("fanOut")
        XCTAssertTrue(waitFor(2.0) { rt.value(of: "cFolder") == .int(6) && rt.value(of: "txCount") == .int(2) })
        XCTAssertEqual(rt.value(of: "cChannels"), .int(5))
        XCTAssertEqual(rt.value(of: "cGroups"), .int(4))
        XCTAssertEqual(rt.value(of: "txHasMore"), .bool(false))

        for i in 0..<5 {
            rt.handle("runTranslate", [.int(i)])
            XCTAssertTrue(waitFor(1.0) { (rt.value(of: "translated")?.asString ?? "").contains("[es/neutral]") })
        }
        rt.handle("runSummarize")
        XCTAssertTrue(waitFor(1.0) { !(rt.value(of: "summary")?.asString ?? "").isEmpty })

        rt.handle("runTranslateChecked")
        XCTAssertTrue(waitFor(1.0) { rt.value(of: "rateHit") == .string("ERR_RATE_LIMITED") })
        let errs = (rt.value(of: "errLog")?.asList ?? []).compactMap(\.asString)
        XCTAssertTrue(errs.contains("telegram.messages.translate:rateLimited"))

        fakeTime += 61.0
        rt.set("rateHit", .string(""))
        rt.handle("runTranslateChecked")
        XCTAssertTrue(waitFor(1.0) { (rt.value(of: "translated")?.asString ?? "").contains("[fr/formal]") })
        XCTAssertEqual(rt.value(of: "rateHit"), .string(""))
    }

    func testStructuredReadErrorOnBudgetExceeded() throws {
        let libs = TelegramReadLibrary.make(
            backend: TelegramReadMockBackend(),
            pluginId: "p.budget",
            grants: [TelegramReadPermission(rawValue: "messages.read"), TelegramReadPermission(rawValue: "chats.read")],
            limits: TelegramReadLimits(concurrent: 1, burst: 5, startsPerSecond: 5)
        )
        let source = try loomFixture("StructuredReadErrorOnBudgetExceeded")
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        XCTAssertTrue(waitFor(1.0) {
            let errs = (rt.value(of: "errors")?.asList ?? []).compactMap(\.asString)
            return errs.contains("telegram.messages.top:budgetExceeded")
        })
    }
}
