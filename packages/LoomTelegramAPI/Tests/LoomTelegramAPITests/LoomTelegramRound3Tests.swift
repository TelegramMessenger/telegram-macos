import AppKit
import Foundation
import LoomBenchSupport
import LoomCompiler
import LoomCore
import LoomTools
import LoomUI
@testable import LoomTelegramAPI
import XCTest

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

    private final class TenKDirectBackend: TelegramIncrementalBackend {
        let messages: [Value]
        private var emitSnapshot: ((Value) -> Void)?
        private var emitDelta: ((TelegramListDelta) -> Void)?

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
            emitSnapshot = emit
            emit(.list(messages))
            return { [weak self] in self?.emitSnapshot = nil }
        }

        func startIncremental(_ source: TelegramReadSource, arguments: TelegramReadArguments, emitSnapshot: @escaping (Value) -> Void, emitDelta: @escaping (TelegramListDelta) -> Void, complete: @escaping () -> Void) -> () -> Void {
            self.emitSnapshot = emitSnapshot
            self.emitDelta = emitDelta
            emitSnapshot(.list(messages))
            return { [weak self] in
                self?.emitSnapshot = nil
                self?.emitDelta = nil
            }
        }

        func pushSnapshot(_ list: [Value]) {
            emitSnapshot?(.list(list))
        }

        func pushOps(_ ops: [LoomListOp]) {
            emitDelta?(TelegramListDelta(field: nil, ops: ops))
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

    private func recordField(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(r)? = value else { return nil }
        return r[key]
    }

    func testEventStreamsAllNineTypedPayloadsAndFiltering() throws {
        let engine = TelegramMockFixtures.standard()
        let libs = engine.makeLibraries(
            pluginId: "org.example.events",
            eventLimits: TelegramEventLimits(maxActiveStreams: 12, maxEventsPerMinute: 120, burst: 20, eventsPerSecond: 20, coalesceWindow: 0.01)
        )
        let source = """
        import telegram
        state evMsg = nil from telegram.events.onNewMessage("mentions", "peer:2:42", true, nil, "deploy", 5)
        state evEdit = nil from telegram.events.onEdit("peer:2:42")
        state evDel = nil from telegram.events.onDelete("peer:2:42")
        state evReact = nil from telegram.events.onReaction("peer:2:42", "message:2:42:0:7")
        state evRead = nil from telegram.events.onReadState("peer:2:42")
        state evType = nil from telegram.events.onTyping("peer:2:42")
        state evChat = nil from telegram.events.onChatListChange("root")
        state evCall = nil from telegram.events.onCall("missed")
        state evStory = nil from telegram.events.onStoryPosted("peer:0:9")
        Text("Events")
        """
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }

        let peer42 = try XCTUnwrap(TelegramReadPeerID("peer:2:42"))
        let peer9 = try XCTUnwrap(TelegramReadPeerID("peer:0:9"))
        let msg7 = try XCTUnwrap(TelegramReadMessageID("message:2:42:0:7"))
        let msgVal = TelegramReadRecords.message(id: "message:2:42:0:77", peerId: "peer:2:42", text: "Please deploy now @me", timestamp: 100, isIncoming: true)

        engine.eventBus.publish(TelegramEvent(
            kind: .newMessage, timestamp: 100, peerId: peer42, messageId: TelegramReadMessageID("message:2:42:0:76"),
            payload: TelegramEventRecords.newMessage(timestamp: 100, peerId: "peer:2:42", messageId: "message:2:42:0:76", message: msgVal, isIncoming: true, isMention: false),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: false, text: "plain deploy")
        ))
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "evMsg"), .null)

        engine.eventBus.publish(TelegramEvent(
            kind: .newMessage, timestamp: 101, peerId: peer42, messageId: TelegramReadMessageID("message:2:42:0:77"),
            payload: TelegramEventRecords.newMessage(timestamp: 101, peerId: "peer:2:42", messageId: "message:2:42:0:77", message: msgVal, isIncoming: true, isMention: true),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: true, text: "Please deploy now @me")
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .edit, timestamp: 102, peerId: peer42, messageId: msg7,
            payload: TelegramEventRecords.edit(timestamp: 102, peerId: "peer:2:42", messageId: msg7.string, message: msgVal, previousText: "old", editedAt: 102)
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .delete, timestamp: 103, peerId: peer42,
            payload: TelegramEventRecords.delete(timestamp: 103, peerId: "peer:2:42", messageIds: ["message:2:42:0:5"])
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .reaction, timestamp: 104, peerId: peer42, messageId: msg7,
            payload: TelegramEventRecords.reaction(timestamp: 104, peerId: "peer:2:42", messageId: msg7.string, reactions: .list([]), added: .list([.string("🔥")]))
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .readState, timestamp: 105, peerId: peer42,
            payload: TelegramEventRecords.readState(timestamp: 105, peerId: "peer:2:42", maxIncomingReadId: 77, maxOutgoingReadId: 70, unreadCount: 0)
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .typing, timestamp: 106, peerId: peer42,
            payload: TelegramEventRecords.typing(timestamp: 106, peerId: "peer:2:42", activities: [TelegramEventRecords.typingActivity(peerId: "peer:0:9", activity: "typing")])
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .chatListChange, timestamp: 107, peerId: peer42,
            payload: TelegramEventRecords.chatListChange(timestamp: 107, folder: "archive", changeKind: "updated", peerIds: ["peer:2:88"]),
            metadata: TelegramEventMetadata(folder: "archive")
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .chatListChange, timestamp: 108, peerId: peer42,
            payload: TelegramEventRecords.chatListChange(timestamp: 108, folder: "root", changeKind: "updated", peerIds: ["peer:2:42"]),
            metadata: TelegramEventMetadata(folder: "root")
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .call, timestamp: 109, peerId: peer9,
            payload: TelegramEventRecords.call(timestamp: 109, peerId: "peer:0:9", callId: "c-ring", state: "ringing", isIncoming: true, isVideo: false),
            metadata: TelegramEventMetadata(callScope: "incoming")
        ))
        engine.eventBus.publish(TelegramEvent(
            kind: .call, timestamp: 110, peerId: peer9,
            payload: TelegramEventRecords.call(timestamp: 110, peerId: "peer:0:9", callId: "c-missed", state: "missed", isIncoming: true, isVideo: true),
            metadata: TelegramEventMetadata(callScope: "missed")
        ))
        engine.eventBus.publish(TelegramEvent(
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
        let cancelPrivate = try XCTUnwrap(bus.subscribe(pluginId: "plug.b", kind: .typing, filter: TelegramEventFilter(), limits: TelegramEventLimits.appDefault) { val in
            privateReceived.append(val)
        })
        defer { cancelPrivate() }
        bus.updateVisibility(TelegramReadVisibility(hiddenPeerIds: ["peer:0:888"], isPrivate: true))
        bus.publish(TelegramEvent(kind: .typing, timestamp: 9, peerId: visiblePeer, payload: TelegramEventRecords.typing(timestamp: 9, peerId: visiblePeer.string, activities: [])))
        XCTAssertEqual(privateReceived, [TelegramReadVisibility.suspended])
    }

    func testConfirmedWritesAllOperationsUndoAndJournal() throws {
        let engine = TelegramMockFixtures.standard()
        let confirmer = TelegramMockConfirmer(approve: true)
        let writeLimits = TelegramWriteLimits(burst: 50, writesPerSecond: 50, minCooldownAfterCancel: 0.01, maxPendingConfirmations: 2, undoWindowSeconds: 300)
        let libs = engine.makeLibraries(
            pluginId: "org.example.writer",
            pluginName: "Writer Plugin",
            confirmer: confirmer,
            writeLimits: writeLimits
        )
        let futureTs = Int(Date().timeIntervalSince1970) + 3600
        let source = """
        import telegram
        state lastResult = nil
        state lastError = ""
        on runSend() {
            try { lastResult = await telegram.write.sendText("peer:2:42", "Hello confirmed world") }
            catch e { lastError = e.code }
        }
        on runReply() {
            try { lastResult = await telegram.write.reply("peer:2:42", "message:2:42:0:7", "Replying cleanly") }
            catch e { lastError = e.code }
        }
        on runForward() {
            try { lastResult = await telegram.write.forward("peer:2:42", ["message:2:42:0:7"], "peer:2:88") }
            catch e { lastError = e.code }
        }
        on runReact() {
            try { lastResult = await telegram.write.react("message:2:42:0:7", "🎉", false) }
            catch e { lastError = e.code }
        }
        on runMarkRead() {
            try { lastResult = await telegram.write.markRead("peer:2:42", "message:2:42:0:9") }
            catch e { lastError = e.code }
        }
        on runDraft() {
            try { lastResult = await telegram.write.saveDraft("peer:2:42", "Draft message text") }
            catch e { lastError = e.code }
        }
        on runPin() {
            try { lastResult = await telegram.write.pin("peer:2:42", "message:2:42:0:9", true, true) }
            catch e { lastError = e.code }
        }
        on runUnpin() {
            try { lastResult = await telegram.write.unpin("peer:2:42", "message:2:42:0:7") }
            catch e { lastError = e.code }
        }
        on runFolder() {
            try { lastResult = await telegram.write.addToFolder(2, "peer:0:9") }
            catch e { lastError = e.code }
        }
        on runMute() {
            try { lastResult = await telegram.write.mute("peer:2:42", 3600) }
            catch e { lastError = e.code }
        }
        on runUnmute() {
            try { lastResult = await telegram.write.unmute("peer:2:42") }
            catch e { lastError = e.code }
        }
        on runSchedule() {
            try { lastResult = await telegram.write.scheduleMessage("peer:2:42", "Scheduled note", \(futureTs)) }
            catch e { lastError = e.code }
        }
        on runPoll() {
            try { lastResult = await telegram.write.createPoll("peer:2:42", "Ship Round 3?", ["Yes", "Definitely"]) }
            catch e { lastError = e.code }
        }
        on runUndo(tok) {
            try { lastResult = await telegram.write.undo(tok) }
            catch e { lastError = e.code }
        }
        Text("Writer")
        """
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)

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

        let initialCount42 = engine.messages(in: "peer:2:42").count
        let sendRes = try invokeAndExpect("runSend")
        XCTAssertEqual(confirmer.proposals.last?.exactPreviewText, "Hello confirmed world")
        XCTAssertEqual(confirmer.proposals.last?.targetTitle, "Design Systems")
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, initialCount42 + 1)
        let sendUndoToken = try XCTUnwrap(recordField(sendRes, "undoToken")?.asString)
        let undoRes = try invokeAndExpect("runUndo", args: [.string(sendUndoToken)])
        XCTAssertEqual(recordField(undoRes, "status"), .string("undone"))
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, initialCount42)

        rt.set("lastResult", .null)
        rt.set("lastError", .string(""))
        rt.handle("runUndo", [.string(sendUndoToken)])
        XCTAssertTrue(waitFor(1.0) { rt.value(of: "lastError") == .string("ERR_UNDO_UNAVAILABLE") })

        let replyRes = try invokeAndExpect("runReply")
        XCTAssertEqual(confirmer.proposals.last?.exactPreviewText, "Replying cleanly")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(replyRes, "undoToken"))])
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, initialCount42)

        let fwdRes = try invokeAndExpect("runForward")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(fwdRes, "undoToken"))])

        let reactRes = try invokeAndExpect("runReact")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(reactRes, "undoToken"))])

        let markReadRes = try invokeAndExpect("runMarkRead", expectUndoable: false)
        XCTAssertEqual(recordField(markReadRes, "undoToken"), .null)

        let draftRes = try invokeAndExpect("runDraft")
        XCTAssertEqual(engine.drafts["peer:2:42"], "Draft message text")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(draftRes, "undoToken"))])
        XCTAssertEqual(engine.drafts["peer:2:42"], "")

        let pinRes = try invokeAndExpect("runPin")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(pinRes, "undoToken"))])

        let unpinRes = try invokeAndExpect("runUnpin")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(unpinRes, "undoToken"))])

        let folderRes = try invokeAndExpect("runFolder")
        XCTAssertTrue(engine.folderPeers[2]?.contains("peer:0:9") == true)
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(folderRes, "undoToken"))])
        XCTAssertFalse(engine.folderPeers[2]?.contains("peer:0:9") == true)

        let muteRes = try invokeAndExpect("runMute")
        XCTAssertNotNil(engine.mutedUntil["peer:2:42"] ?? nil)
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(muteRes, "undoToken"))])

        _ = try invokeAndExpect("runUnmute")

        let schedRes = try invokeAndExpect("runSchedule")
        XCTAssertEqual(engine.scheduledMessages["peer:2:42"]?.count, 1)
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(schedRes, "undoToken"))])
        XCTAssertEqual(engine.scheduledMessages["peer:2:42"]?.count, 0)

        let pollRes = try invokeAndExpect("runPoll")
        _ = try invokeAndExpect("runUndo", args: [try XCTUnwrap(recordField(pollRes, "undoToken"))])

        let journalEntries = engine.journal.entries(for: "org.example.writer")
        XCTAssertGreaterThanOrEqual(journalEntries.count, 24)
        XCTAssertTrue(journalEntries.contains { $0.operation == .sendText && $0.decision == .executed })
        XCTAssertTrue(journalEntries.contains { $0.operation == .undo && $0.decision == .undone })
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
        let engine = TelegramMockFixtures.standard()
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
            TelegramWriteBroker(pluginId: "org.example.confirmation", backend: engine, confirmer: confirmer,
                                journal: engine.journal, limits: TelegramWriteLimits(burst: 1, writesPerSecond: 1),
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
        let before = engine.messages(in: "peer:2:42").count
        send(first)
        send(second)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first.flatMap { try? $0.get() })
        confirm?()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, before + 1)

        time += 2
        send(second)
        grants.remove(grant)
        confirm?()
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, before + 1)

        time += 2
        grants.insert(grant)
        send(second)
        visibility = TelegramReadVisibility(hiddenPeerIds: ["peer:2:42"], isPrivate: false)
        confirm?()
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, before + 1)
    }

    func testWriteSecurityPermissionsAdminRateLimitsAndAntiAutoConfirm() throws {
        let sendDocSource = """
        import telegram
        state out = nil
        state errCode = ""
        on go(peer, text) {
            out = nil
            errCode = ""
            try { out = await telegram.write.sendText(peer, text) }
            catch e { errCode = e.code }
        }
        on tryPin(peer, msg) {
            out = nil
            errCode = ""
            try { out = await telegram.write.pin(peer, msg) }
            catch e { errCode = e.code }
        }
        Text(errCode)
        """

        let engine = TelegramMockFixtures.withHiddenChats(["peer:0:777"])
        let approveConfirmer = TelegramMockConfirmer(approve: true)

        let noGrantLibs = engine.makeLibraries(pluginId: "p.nogrant", confirmer: approveConfirmer, grants: [TelegramReadPermission(rawValue: "messages.read")])
        let noGrantDoc = try LoomCompiler.compile(sendDocSource, libraries: noGrantLibs, trust: .user)
        let noGrantRt = LoomRuntime(document: noGrantDoc, libraries: noGrantLibs, trust: .user)
        noGrantRt.handle("go", [.string("peer:2:42"), .string("blocked")])
        XCTAssertTrue(waitFor(1.0) { noGrantRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })
        XCTAssertTrue(approveConfirmer.proposals.isEmpty)

        let bgLibs = engine.makeLibraries(pluginId: "p.bg", confirmer: approveConfirmer, isBackground: true)
        let bgRt = LoomRuntime(document: noGrantDoc, libraries: bgLibs, trust: .user)
        bgRt.handle("go", [.string("peer:2:42"), .string("bg blocked")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })
        XCTAssertTrue(approveConfirmer.proposals.isEmpty)

        let nilConfirmerLibs = engine.makeLibraries(pluginId: "p.nil", confirmer: nil)
        let nilRt = LoomRuntime(document: noGrantDoc, libraries: nilConfirmerLibs, trust: .user)
        nilRt.handle("go", [.string("peer:2:42"), .string("no sheet")])
        XCTAssertTrue(waitFor(1.0) { nilRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })

        let forgedConfirmer = CustomConfirmer { proposal, _, done in
            let wrongAuthority = TelegramWriteHostAuthority()
            done(proposal.approve(hostAuthority: wrongAuthority))
        }
        let forgedLibs = engine.makeLibraries(pluginId: "p.forged", confirmer: forgedConfirmer)
        let forgedRt = LoomRuntime(document: noGrantDoc, libraries: forgedLibs, trust: .user)
        let beforeForged = engine.messages(in: "peer:2:42").count
        forgedRt.handle("go", [.string("peer:2:42"), .string("forged")])
        XCTAssertTrue(waitFor(1.0) { forgedRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(forgedRt.value(of: "out"), "status"), .string("cancelled"))
        XCTAssertEqual(recordField(forgedRt.value(of: "out"), "errorCode"), .string("ERR_CONFIRMATION_CANCELLED"))
        XCTAssertEqual(engine.messages(in: "peer:2:42").count, beforeForged)

        let (cancelEngine, cancelConfirmer) = TelegramMockFixtures.scenario(.writeConfirmCancel)
        let cancelLibs = cancelEngine.makeLibraries(pluginId: "p.cancel", confirmer: cancelConfirmer, writeLimits: TelegramWriteLimits(burst: 5, writesPerSecond: 5, minCooldownAfterCancel: 5.0))
        let cancelRt = LoomRuntime(document: noGrantDoc, libraries: cancelLibs, trust: .user)
        cancelRt.handle("go", [.string("peer:2:42"), .string("cancelled text")])
        XCTAssertTrue(waitFor(1.0) { cancelRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(cancelRt.value(of: "out"), "ok"), .bool(false))
        XCTAssertEqual(recordField(cancelRt.value(of: "out"), "status"), .string("cancelled"))
        cancelRt.handle("go", [.string("peer:2:42"), .string("cooldown test")])
        XCTAssertTrue(waitFor(1.0) { cancelRt.value(of: "errCode") == .string("ERR_RATE_LIMITED") })

        let (nonAdminEngine, nonAdminConfirmer) = TelegramMockFixtures.scenario(.adminPinDenied)
        let nonAdminLibs = nonAdminEngine.makeLibraries(pluginId: "p.pin", confirmer: nonAdminConfirmer)
        let nonAdminRt = LoomRuntime(document: noGrantDoc, libraries: nonAdminLibs, trust: .user)
        nonAdminRt.handle("tryPin", [.string("peer:2:42"), .string("message:2:42:0:7")])
        XCTAssertTrue(waitFor(1.0) { nonAdminRt.value(of: "errCode") == .string("ERR_ADMIN_REQUIRED") })
        XCTAssertTrue(nonAdminConfirmer.proposals.isEmpty)

        let hiddenLibs = engine.makeLibraries(pluginId: "p.hidden", confirmer: approveConfirmer)
        let hiddenRt = LoomRuntime(document: noGrantDoc, libraries: hiddenLibs, trust: .user)
        hiddenRt.handle("go", [.string("peer:0:777"), .string("hidden")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_HIDDEN_PEER") })

        hiddenRt.handle("go", [.string("peer:3:99"), .string("secret")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_INVALID_ARGUMENTS") || hiddenRt.value(of: "errCode") == .string("ERR_SECRET_CHAT_FORBIDDEN") })

        engine.updateVisibility(TelegramReadVisibility(hiddenPeerIds: ["peer:0:777"], isPrivate: true))
        hiddenRt.handle("go", [.string("peer:2:42"), .string("private space")])
        XCTAssertTrue(waitFor(1.0) { hiddenRt.value(of: "errCode") == .string("ERR_PRIVATE_SPACE_SUSPENDED") })
        engine.updateVisibility(TelegramReadVisibility(hiddenPeerIds: ["peer:0:777"], isPrivate: false))

        let tightLibs = engine.makeLibraries(pluginId: "p.tight", confirmer: approveConfirmer, writeLimits: TelegramWriteLimits(burst: 1, writesPerSecond: 0.01, minCooldownAfterCancel: 0, maxPendingConfirmations: 1))
        let tightRt = LoomRuntime(document: noGrantDoc, libraries: tightLibs, trust: .user)
        tightRt.handle("go", [.string("peer:2:42"), .string("first")])
        XCTAssertTrue(waitFor(1.0) { tightRt.value(of: "out") != .null })
        tightRt.handle("go", [.string("peer:2:42"), .string("second")])
        XCTAssertTrue(waitFor(1.0) { tightRt.value(of: "errCode") == .string("ERR_RATE_LIMITED") })
    }

    func testPowerQueriesAnalyticsRankedSearchThreadsAndInsights() throws {
        let engine = TelegramMockFixtures.highVolume(messageCount: 600)
        var offMainThread = false
        let statsExp = expectation(description: "off-main stats")
        let samples = engine.messages(in: "peer:2:42").map {
            TelegramAnalyticsSample(id: $0.id, peerId: $0.peerId, authorId: $0.authorId, authorTitle: $0.authorId == "peer:0:9" ? "Avery Chen" : "Sam Patel", text: $0.text, timestamp: $0.timestamp, mediaKinds: $0.mediaKinds, hasLink: $0.linkUrl != nil)
        }
        var statsValue: Value?
        TelegramMessageAnalyticsEngine.computeAsync(peerId: "peer:2:42", samples: samples, maxMessages: 250, topWordsLimit: 10) { value in
            offMainThread = !Thread.isMainThread
            statsValue = value
            statsExp.fulfill()
        }
        wait(for: [statsExp], timeout: 3.0)
        XCTAssertTrue(offMainThread)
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

        let std = TelegramMockFixtures.standard()
        let libs = std.makeLibraries(pluginId: "org.example.power")
        let docSource = """
        import telegram
        state stats = nil from telegram.analytics.messageStats("peer:2:42", nil, nil, 100, 5)
        state ranked = nil from telegram.search.ranked("Loom TelegramEngine", nil, "all", nil, nil, 10, nil)
        state ctx = nil from telegram.messages.context("peer:2:42", "message:2:42:0:7", 2, 2)
        state tree = nil from telegram.messages.threadTree("peer:2:42", "message:2:42:0:7", 4, 20)
        state reactors = nil from telegram.messages.reactors("message:2:42:0:7", nil, 10, nil)
        state receipts = nil from telegram.messages.readReceipts("message:2:42:0:7")
        state previews = nil from telegram.messages.linkPreviews("peer:2:42", nil, 10, nil)
        state sim = nil from telegram.profile.similarity("peer:2:42", 10)
        state names = nil from telegram.profile.usernames("peer:2:42")
        state collectible = nil from telegram.profile.collectibleUsername("loomui")
        state boosts = nil from telegram.chats.boostsAndPremium("peer:2:42")
        state translated = nil from telegram.messages.translate("message:2:42:0:7", "es", "neutral")
        state summarized = nil from telegram.messages.summarize("message:2:42:0:7", "en")
        state windowPage = nil from telegram.messages.window("peer:2:42", "message:2:42:0:7", 5, nil, "around")
        Text("Power")
        """
        let doc = try LoomCompiler.compile(docSource, libraries: libs, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        XCTAssertTrue(waitFor(2.0) { rt.value(of: "stats") != .null && rt.value(of: "ranked") != .null })
        _ = rt.flush()

        XCTAssertEqual(recordField(rt.value(of: "stats"), "scannedCount"), .int(5))
        let rankedHits = recordField(rt.value(of: "ranked"), "items")?.asList ?? []
        XCTAssertGreaterThanOrEqual(rankedHits.count, 1)
        XCTAssertEqual(recordField(recordField(rankedHits.first, "message"), "id"), .string("message:2:42:0:7"))
        XCTAssertEqual(recordField(rt.value(of: "ctx"), "before")?.asList?.count, 2)
        XCTAssertEqual(recordField(rt.value(of: "ctx"), "after")?.asList?.count, 2)
        XCTAssertEqual(recordField(rt.value(of: "tree"), "totalNodes"), .int(4))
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

    func testPerformanceSharedHubIncrementalOpsPaginationAndMemoryCaps() throws {
        let engine = TelegramMockFixtures.standard()
        let docSource = """
        import telegram
        state messages = [] from telegram.chats.lastMessages("peer:2:42", 20)
        ScrollView {
            LazyVStack {
                for m in messages key m.id {
                    Text(m.text).id(m.id)
                }
            }
        }
        """
        var runtimes: [LoomRuntime] = []
        for i in 0..<10 {
            let libs = engine.makeLibraries(pluginId: "org.example.sub\(i)", useSharedHub: true)
            let doc = try LoomCompiler.compile(docSource, libraries: libs, trust: .user)
            let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)
            rt.activateSources()
            _ = rt.flush()
            runtimes.append(rt)
        }
        XCTAssertEqual(engine.upstreamStartCount, 1)
        XCTAssertEqual(engine.sharedHub.metrics.activeUpstreamCount, 1)
        XCTAssertEqual(engine.sharedHub.metrics.activeSubscriberCount, 10)
        XCTAssertEqual(engine.sharedHub.metrics.dedupeHits, 9)

        let newMsg = TelegramMockEngine.StoredMessage(
            id: "message:2:42:0:999", peerId: "peer:2:42", authorId: "peer:0:9",
            author: TelegramReadRecords.peer(id: "peer:0:9", kind: "user", title: "Avery Chen"),
            text: "Incremental insert!", timestamp: 1_795_500_000, isIncoming: true, isRead: false,
            isEdited: false, editedAt: nil, isPinned: false, replyToMessageId: nil, threadId: nil,
            reactions: [:], mediaKinds: [], linkUrl: nil, linkTitle: nil, linkSite: nil
        )
        engine.pushIncrementalInsert(peerId: "peer:2:42", message: newMsg, at: 0)
        engine.pushIncrementalPatch(peerId: "peer:2:42", messageId: "message:2:42:0:999", fields: ["text": .string("Incremental patched!")])
        for rt in runtimes {
            _ = rt.flush()
            let first = rt.value(of: "messages")?.asList?.first
            XCTAssertEqual(recordField(first, "id"), .string("message:2:42:0:999"))
            XCTAssertEqual(recordField(first, "text"), .string("Incremental patched!"))
        }
        XCTAssertGreaterThanOrEqual(engine.sharedHub.metrics.incrementalOpsDelivered, 2)

        engine.pushIncrementalMove(peerId: "peer:2:42", messageId: "message:2:42:0:999", to: 2)
        engine.pushIncrementalRemove(peerId: "peer:2:42", messageId: "message:2:42:0:999")
        for rt in runtimes {
            _ = rt.flush()
            let ids = (rt.value(of: "messages")?.asList ?? []).compactMap { recordField($0, "id")?.asString }
            XCTAssertFalse(ids.contains("message:2:42:0:999"))
        }

        for i in 0..<9 { runtimes[i].stopSources() }
        XCTAssertEqual(engine.sharedHub.metrics.activeUpstreamCount, 1)
        runtimes[9].stopSources()
        XCTAssertEqual(engine.sharedHub.metrics.activeUpstreamCount, 0)

        let window = TelegramPaginationWindow(windowSize: 50, maxRetained: 200)
        let firstBatch = (0..<50).map { Value.record(["id": .string("m-\($0)")]) }
        window.reset(with: firstBatch, startIndex: 0, totalKnown: 10_000)
        for page in 1..<8 {
            let batch = (0..<50).map { Value.record(["id": .string("m-\(page * 50 + $0)")]) }
            let ops = window.appendOlder(batch, totalKnown: 10_000)
            XCTAssertFalse(ops.isEmpty)
        }
        XCTAssertEqual(window.currentItems.count, 200)
        XCTAssertEqual(window.windowStart, 200)
        XCTAssertEqual(window.windowEnd, 400)
        let prependOps = window.prependNewer([.record(["id": .string("m-new")])], totalKnown: 10_001)
        XCTAssertEqual(window.currentItems.count, 200)
        XCTAssertEqual(prependOps.count, 2)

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

    func testRound3TenThousandMessageIncrementalPerf() throws {
        _ = NSApplication.shared
        let docSource = """
        import telegram
        state messages = [] from telegram.chats.lastMessages("peer:2:42", 200)
        ScrollView {
            LazyVStack {
                for m in messages key m.id {
                    Text(m.text).id(m.id)
                }
            }
        }
        """
        let total = 10_000
        let frame = NSRect(x: 0, y: 0, width: 420, height: 640)
        let snapBackend = TenKDirectBackend(count: total)
        let snapLibs = TelegramReadLibrary.make(backend: snapBackend, limits: TelegramReadLimits(concurrent: 8, burst: 100, startsPerSecond: 100, updateBurst: 100, updatesPerSecond: 1000))
        let doc = try LoomCompiler.compile(docSource, libraries: snapLibs, trust: .app)
        var snapCtx = LoomUIContext(theme: .light, localize: { $0 })
        snapCtx.libraries = snapLibs
        let memBeforeSnap = LoomBenchCounters.footprintKB()
        let snapView = LoomView(document: doc, context: snapCtx, frame: frame, trust: .app)
        snapView.updateNow()
        let memAfterSnap = LoomBenchCounters.footprintKB()

        var snapState = snapBackend.messages
        let arrival = TelegramReadRecords.message(id: "message:2:42:0:10001", peerId: "peer:2:42", text: "Live arrival", timestamp: 1_795_020_000, isIncoming: true, isRead: false)
        let arrival2 = TelegramReadRecords.message(id: "message:2:42:0:10002", peerId: "peer:2:42", text: "Live arrival #2", timestamp: 1_795_020_005, isIncoming: true, isRead: false)
        let editedArrival = TelegramReadRecords.message(id: "message:2:42:0:10001", peerId: "peer:2:42", text: "Live arrival edited", timestamp: 1_795_020_000, isIncoming: true, isRead: true, isEdited: true, editedAt: 1_795_020_010)

        func measureBlock(_ work: () -> Void) -> (ms: Double, instructions: UInt64) {
            let c0 = LoomBenchCounters.counters()
            let t0 = DispatchTime.now().uptimeNanoseconds
            work()
            let t1 = DispatchTime.now().uptimeNanoseconds
            let c1 = LoomBenchCounters.counters()
            let insns = (c0 != nil && c1 != nil && c1!.instructions >= c0!.instructions) ? (c1!.instructions - c0!.instructions) : 0
            return (Double(t1 - t0) / 1_000_000.0, insns)
        }

        let fullAppend = measureBlock {
            var next = snapState
            next.insert(arrival, at: 0)
            snapState = next
            snapBackend.pushSnapshot(next)
            snapView.updateNow()
        }
        let fullEdit = measureBlock {
            var next = snapState
            next[0] = editedArrival
            snapState = next
            snapBackend.pushSnapshot(next)
            snapView.updateNow()
        }
        let fullDelete = measureBlock {
            var next = snapState
            next.remove(at: 500)
            snapState = next
            snapBackend.pushSnapshot(next)
            snapView.updateNow()
        }
        XCTAssertEqual(snapView.runtime.value(of: "messages")?.asList?.count, total)
        snapView.runtime.stopSources()

        let incBackend = TenKDirectBackend(count: total)
        let sharedHub = TelegramSharedSubscriptionHub()
        let incLibs = TelegramReadLibrary.make(
            backend: incBackend,
            sharedHub: sharedHub,
            limits: TelegramReadLimits(concurrent: 8, burst: 100, startsPerSecond: 100, updateBurst: 100, updatesPerSecond: 1000)
        )
        var incCtx = LoomUIContext(theme: .light, localize: { $0 })
        incCtx.libraries = incLibs
        let incView = LoomView(document: doc, context: incCtx, frame: frame, trust: .app)
        incView.updateNow()
        let memAfterInc = LoomBenchCounters.footprintKB()

        let incAppendFirst = measureBlock {
            incBackend.pushOps([.insert(at: 0, record: arrival)])
            incView.updateNow()
        }
        let incEdit = measureBlock {
            incBackend.pushOps([.patch(key: .string("message:2:42:0:10001"), fields: ["text": .string("Live arrival edited"), "isEdited": .bool(true), "isRead": .bool(true)], at: 0)])
            incView.updateNow()
        }
        let incDelete = measureBlock {
            incBackend.pushOps([.remove(key: .string("message:2:42:0:500"), at: 500)])
            incView.updateNow()
        }
        let incMove = measureBlock {
            incBackend.pushOps([.move(key: .string("message:2:42:0:10001"), to: 10, from: 0)])
            incView.updateNow()
        }
        let incAppendSteady = measureBlock {
            incBackend.pushOps([.insert(at: 0, record: arrival2)])
            incView.updateNow()
        }
        let memAfterOps = LoomBenchCounters.footprintKB()
        let fullRetainedBytes = TelegramValueSizer.estimateBytes(incView.runtime.value(of: "messages") ?? .null, limit: 64 * 1024 * 1024) ?? 0
        XCTAssertEqual(incView.runtime.value(of: "messages")?.asList?.count, total + 1)
        incView.runtime.stopSources()

        let win = TelegramPaginationWindow(windowSize: 50, maxRetained: 200)
        win.reset(with: Array(incBackend.messages.prefix(50)), startIndex: 0, totalKnown: total)
        for p in 1..<20 {
            _ = win.appendOlder(Array(incBackend.messages[(p * 50)..<((p + 1) * 50)]), totalKnown: total)
        }
        let windowMemAfter = LoomBenchCounters.footprintKB()
        let windowRetainedBytes = TelegramValueSizer.estimateBytes(.list(win.currentItems), limit: 64 * 1024 * 1024) ?? 0
        XCTAssertEqual(win.currentItems.count, 200)
        XCTAssertLessThan(windowRetainedBytes, fullRetainedBytes / 20)

        let summary = String(
            format: "ROUND3_PERF_10K full(append=%.3fms/%llu insns, edit=%.3fms/%llu insns, delete=%.3fms/%llu insns) | incremental(append1=%.3fms/%llu insns, appendSteady=%.3fms/%llu insns, edit=%.3fms/%llu insns, delete=%.3fms/%llu insns, move=%.3fms/%llu insns) | retainedKB(full10k=%.1f, window200=%.1f) | physFootprintKB(before=%.1f, afterSnap=%.1f, afterInc=%.1f, afterOps=%.1f, afterWin=%.1f)",
            fullAppend.ms, fullAppend.instructions, fullEdit.ms, fullEdit.instructions, fullDelete.ms, fullDelete.instructions,
            incAppendFirst.ms, incAppendFirst.instructions, incAppendSteady.ms, incAppendSteady.instructions, incEdit.ms, incEdit.instructions, incDelete.ms, incDelete.instructions, incMove.ms, incMove.instructions,
            Double(fullRetainedBytes) / 1024.0, Double(windowRetainedBytes) / 1024.0,
            memBeforeSnap, memAfterSnap, memAfterInc, memAfterOps, windowMemAfter
        )
        print(summary)
        XCTAssertLessThan(incEdit.instructions, fullEdit.instructions)
        XCTAssertLessThan(incAppendSteady.ms, 50.0)
        XCTAssertLessThan(incEdit.ms, 50.0)
        XCTAssertLessThan(incDelete.ms, 50.0)
    }

    func testDeveloperErgonomicsCatalogAutocompleteErrorCodesAndFixtures() throws {
        XCTAssertEqual(TelegramReadSource.allCases.count, 216)
        XCTAssertEqual(TelegramWriteOperation.allCases.count, 31)
        XCTAssertEqual(
            TelegramReadLibrary.declaration.functions.count,
            216 + TelegramReadLibrary.asyncEligibleSources.count + 31
        )
        XCTAssertEqual(TelegramAPICatalog.functions.count, 247)
        XCTAssertEqual(TelegramAPICatalog.errorCodes.count, 17)
        XCTAssertGreaterThanOrEqual(TelegramAPICatalog.records.count, 29)

        for fn in TelegramAPICatalog.functions {
            XCTAssertFalse(fn.summary.isEmpty, fn.name)
            XCTAssertFalse(fn.returnType.isEmpty, fn.name)
            XCTAssertFalse(fn.examples.isEmpty, fn.name)
            XCTAssertFalse(fn.errorCodes.isEmpty, fn.name)
            if fn.name.hasPrefix("telegram.write.") {
                XCTAssertEqual(fn.kind, "async")
                XCTAssertTrue(fn.requiresConfirmation)
            }
        }

        let jsonData = try TelegramAPICatalog.exportJSON()
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual((decoded["functions"] as? [[String: Any]])?.count, 247)
        XCTAssertEqual((decoded["errorCodes"] as? [[String: Any]])?.count, 17)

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
        let sig = LoomCompletion.signature(sigSource, cursor: sigSource.utf8.count, data: completionData)
        XCTAssertTrue(sig?.contains("telegram.write.sendText") == true)
        XCTAssertTrue(sig?.contains("text") == true)

        let manifestURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LoomTelegramLab/Gallery/demo.telegram.libraries.json")
        let manifestJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        let manifestFunctions = try XCTUnwrap(manifestJSON["functions"] as? [[String: Any]])
        XCTAssertEqual(manifestFunctions.count, 247)
        XCTAssertEqual(manifestFunctions.first(where: { ($0["name"] as? String) == "telegram.write.sendText" })?["kind"] as? String, "async")

        let emptyEngine = TelegramMockFixtures.empty()
        XCTAssertTrue(emptyEngine.messages(in: "peer:2:42").isEmpty)
        let hvEngine = TelegramMockFixtures.highVolume(messageCount: 100)
        XCTAssertEqual(hvEngine.messages(in: "peer:2:42").count, 100)
    }

    func testScopedWriteGrantsAndScheduledMutePolicy() throws {
        let engine = TelegramMockFixtures.standard()
        let confirmer = TelegramMockConfirmer(approve: true)
        let writeLimits = TelegramWriteLimits(burst: 20, writesPerSecond: 20, minCooldownAfterCancel: 0)
        let source = """
        import telegram
        state out = nil
        state errCode = ""
        on doDraft() {
            out = nil; errCode = ""
            try { out = await telegram.write.saveDraft("peer:2:42", "Narrow draft") }
            catch e { errCode = e.code }
        }
        on doSend() {
            out = nil; errCode = ""
            try { out = await telegram.write.sendText("peer:2:42", "Denied send") }
            catch e { errCode = e.code }
        }
        on doMarkRead() {
            out = nil; errCode = ""
            try { out = await telegram.write.markRead("peer:2:42") }
            catch e { errCode = e.code }
        }
        on doMute(peer) {
            out = nil; errCode = ""
            try { out = await telegram.write.mute(peer, 3600) }
            catch e { errCode = e.code }
        }
        Text("")
        """

        let draftLibs = engine.makeLibraries(pluginId: "p.draft", confirmer: confirmer, grants: [TelegramWritePermission.draftsWrite], writeLimits: writeLimits)
        let doc = try LoomCompiler.compile(source, libraries: draftLibs, trust: .user)
        let draftRt = LoomRuntime(document: doc, libraries: draftLibs, trust: .user)
        draftRt.handle("doDraft")
        XCTAssertTrue(waitFor(1.0) { draftRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(draftRt.value(of: "out"), "ok"), .bool(true))
        XCTAssertEqual(engine.drafts["peer:2:42"], "Narrow draft")
        draftRt.handle("doSend")
        XCTAssertTrue(waitFor(1.0) { draftRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })

        let markLibs = engine.makeLibraries(pluginId: "p.mark", confirmer: confirmer, grants: [TelegramWritePermission.messagesMarkRead], writeLimits: writeLimits)
        let markRt = LoomRuntime(document: doc, libraries: markLibs, trust: .user)
        markRt.handle("doMarkRead")
        XCTAssertTrue(waitFor(1.0) { markRt.value(of: "out") != .null })
        XCTAssertEqual(recordField(markRt.value(of: "out"), "ok"), .bool(true))
        markRt.handle("doSend")
        XCTAssertTrue(waitFor(1.0) { markRt.value(of: "errCode") == .string("ERR_PERMISSION_DENIED") })

        let scheduledEngine = TelegramMockFixtures.withHiddenChats(["peer:0:777"])
        let bgLibs = scheduledEngine.makeLibraries(
            pluginId: "p.focus",
            confirmer: nil,
            grants: [TelegramWritePermission.chatsMuteScheduled],
            writeLimits: writeLimits,
            isBackground: true,
            scheduledMutePolicy: { peer, op, _ in
                peer.string == "peer:2:42" && (op == .mute || op == .unmute)
            }
        )
        let bgRt = LoomRuntime(document: doc, libraries: bgLibs, trust: .user)
        bgRt.handle("doMute", [.string("peer:2:42")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_UNAVAILABLE") })
        XCTAssertNil(scheduledEngine.mutedUntil["peer:2:42"] ?? nil)

        bgRt.handle("doMute", [.string("peer:2:88")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_CONFIRMATION_REQUIRED") })

        bgRt.handle("doMute", [.string("peer:0:777")])
        XCTAssertTrue(waitFor(1.0) { bgRt.value(of: "errCode") == .string("ERR_HIDDEN_PEER") })
    }

    func testAsyncReadOverloadsFanOutAIRateLimitAndStructuredReadErrors() throws {
        var fakeTime: TimeInterval = 1_000
        let engine = TelegramMockFixtures.standard()
        let libs = engine.makeLibraries(
            pluginId: "p.async",
            grants: [
                TelegramReadPermission(rawValue: "messages.read"),
                TelegramReadPermission(rawValue: "stars.read"),
                TelegramReadPermission(rawValue: "gifts.read"),
            ],
            limits: TelegramReadLimits(concurrent: 8, burst: 20, startsPerSecond: 20),
            now: { fakeTime }
        )
        let source = """
        import telegram
        state cChannels = 0
        state cGroups = 0
        state cFolder = 0
        state txCount = 0
        state txHasMore = false
        state translated = ""
        state summary = ""
        state rateHit = ""
        state errLog = []
        state unseenReplies = nil from telegram.messages.unseenReplies("peer:2:42", 10)
        state catalog = nil from telegram.gifts.catalog()
        state msgs = nil from telegram.chats.lastMessages("peer:2:42", 5)

        on readError(src, reason) {
            errLog = errLog + ["\\(src):\\(reason)"]
        }
        on fanOut() {
            cChannels = await telegram.search.count("loom", "all", nil, nil, nil, nil, "channels", nil)
            cGroups = await telegram.search.count("loom", "all", nil, nil, nil, nil, "groups", nil)
            cFolder = await telegram.search.count("loom", "all", nil, nil, nil, nil, "everywhere", 2)
            let tx = await telegram.stars.transactions("incoming", nil, 10)
            txCount = count(tx.items ?? [])
            txHasMore = tx.hasMore ?? false
        }
        on runTranslate(n) {
            let res = await telegram.messages.translate("message:2:42:0:7", "es", "neutral")
            translated = res.translatedText ?? ""
        }
        on runTranslateChecked() {
            try {
                let res = await telegram.messages.translate("message:2:42:0:7", "fr", "formal")
                translated = res.translatedText ?? ""
            } catch e {
                rateHit = e.code
            }
        }
        on runSummarize() {
            let res = await telegram.messages.summarize("message:2:42:0:7", "en")
            summary = res.summaryText ?? ""
        }
        Text("")
        """
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        _ = rt.flush()

        let replies = recordField(rt.value(of: "unseenReplies"), "items")?.asList ?? []
        XCTAssertFalse(replies.isEmpty)
        let msgs = rt.value(of: "msgs")?.asList ?? []
        let msg8 = msgs.first { recordField($0, "id") == .string("message:2:42:0:8") }
        XCTAssertEqual(recordField(recordField(msg8, "webPage"), "siteName"), .string("Telegram Blog"))
        XCTAssertEqual(recordField(msg8, "entities")?.asList?.count, 1)
        let msg9 = msgs.first { recordField($0, "id") == .string("message:2:42:0:9") }
        XCTAssertEqual(recordField(msg9, "replyToAuthorId"), .string("peer:0:9"))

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
        let engine = TelegramMockFixtures.standard()
        let libs = engine.makeLibraries(
            pluginId: "p.budget",
            grants: [TelegramReadPermission(rawValue: "messages.read"), TelegramReadPermission(rawValue: "chats.read")],
            limits: TelegramReadLimits(concurrent: 1, burst: 5, startsPerSecond: 5)
        )
        let source = """
        import telegram
        state errors = []
        state a = nil from telegram.chats.list()
        state b = nil from telegram.messages.top("peer:2:42")
        on readError(src, reason) {
            errors = errors + ["\\(src):\\(reason)"]
        }
        Text("")
        """
        let doc = try LoomCompiler.compile(source, libraries: libs, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: libs, trust: .user)
        rt.activateSources()
        defer { rt.stopSources() }
        XCTAssertTrue(waitFor(1.0) {
            let errs = (rt.value(of: "errors")?.asList ?? []).compactMap(\.asString)
            return errs.contains("telegram.messages.top:budgetExceeded")
        })
    }
}
