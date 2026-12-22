import Foundation
import LoomCompiler
import LoomCore
import LoomTools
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

        func pushPage(_ page: Value) {
            emitSnapshot?(page)
        }

        func pushField(_ field: String, _ ops: [LoomListOp]) {
            emitDelta?(TelegramListDelta(field: field, ops: ops))
        }

        func pushOps(_ ops: [LoomListOp], fallback: (() -> Value)? = nil) {
            emitDelta?(TelegramListDelta(field: nil, ops: ops, fallbackSnapshot: fallback))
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
        let source = try loomFixture("EventStreamsAllNineTypedPayloadsAndFiltering")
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
        let handlers: [(String, String, String)] = [
            ("runSend", "", #"telegram.write.sendText("peer:2:42", "Hello confirmed world")"#),
            ("runReply", "", #"telegram.write.reply("peer:2:42", "message:2:42:0:7", "Replying cleanly")"#),
            ("runForward", "", #"telegram.write.forward("peer:2:42", ["message:2:42:0:7"], "peer:2:88")"#),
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
        let sendDocSource = try loomFixture("WriteSecurityPermissionsAdminRateLimitsAndAntiAutoConfirm")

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

    func testSearchWordsPreserveUnicodeBoundariesCaseAndLongMessages() {
        let ascii = String(String.UnicodeScalarView((0..<128).compactMap(UnicodeScalar.init)))
        XCTAssertEqual(TelegramMessageAnalyticsEngine.tokenizeWords(ascii), ["0123456789", "abcdefghijklmnopqrstuvwxyz", "abcdefghijklmnopqrstuvwxyz"])
        let long = String(repeating: "AB12", count: 1024)
        for text in ["", " .-_", "Café, cafe\u{301} / ΑΒΣ 夢見た📝Istanbul １２３", long, long + " café\u{301} " + long,
                     "ΟΣ'Α Σ.Σ 👩🏽‍💻É 1️⃣x\u{301}\r\nΣΣ", "İstanbul_あいう・漢字 اَلْعَرَبِيَّةُ 🏳️‍🌈end!",
                     "a\u{200d}b#\u{301}C\u{0}42", "LatinΜΙΞ123Осень"] {
            let expected = text.unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map { String($0).lowercased() }
            XCTAssertEqual(TelegramMessageAnalyticsEngine.tokenizeWords(text), expected)
        }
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
            let terms = Set(TelegramMessageAnalyticsEngine.tokenizeWords(query))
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

    func testMessageStatsRankOnlyTheRequestedPrefix() {
        let counts = Dictionary(uniqueKeysWithValues: (0..<8000).map { (String($0), $0) })
        var comparisons = 0
        let best = TelegramMessageAnalyticsEngine.topEntries(counts, limit: 1) { lhs, rhs in
            comparisons += 1
            return lhs.value > rhs.value
        }
        XCTAssertEqual(best.map(\.key), ["7999"])
        XCTAssertEqual(comparisons, counts.count - 1)
    }

    func testMessageStatsCutOffTiesByKeyAndKeepFirstSenderTitle() throws {
        var rows: [TelegramAnalyticsSample] = []
        var counts: [String: Int] = [:]
        for i in (0..<801).reversed() {
            let key = "écho\(i)"
            let count = 1 + i % 4
            counts[key] = count
            for j in 0..<count {
                rows.append(TelegramAnalyticsSample(id: String(rows.count), peerId: "peer:2:42", authorId: key,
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
            TelegramAnalyticsSample(id: String(stamp), peerId: "peer:2:42", authorId: nil, authorTitle: "", text: text, timestamp: stamp)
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
        let docSource = try loomFixture("PowerQueriesAnalyticsRankedSearchThreadsAndInsights")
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
        let docSource = try loomFixture("PerformanceSharedHubIncrementalOpsPaginationAndMemoryCaps")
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
            text: "Incremental insert!", timestamp: 1_795_500_000, isIncoming: true, isRead: false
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
        for mode in ["snapshot", "automatic", "incremental"] {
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
                    onSnapshot: { _ in receive() }, onDelta: { _ in receive() }, onComplete: {}
                ))
            }
            backend.pushSnapshot([["id": 1], ["id": 2]])
            let before = hub.metrics
            armed = true
            switch mode {
            case "snapshot":
                backend.pushSnapshot([])
            case "automatic":
                backend.pushSnapshot([["id": 1], ["id": 2, "name": "new"]])
            default:
                backend.pushOps([.remove(key: 2, at: 1)])
            }
            XCTAssertEqual(callbacks, 1, mode)
            XCTAssertEqual(hub.metrics.activeUpstreamCount, 0, mode)
            XCTAssertEqual(hub.metrics.activeSubscriberCount, 0, mode)
            XCTAssertEqual(hub.metrics.fullSnapshotsDelivered - before.fullSnapshotsDelivered, mode == "snapshot" ? 1 : 0, mode)
            XCTAssertEqual(hub.metrics.incrementalOpsDelivered - before.incrementalOpsDelivered, mode == "snapshot" ? 0 : 1, mode)
        }
    }

    func testSharedListKeysAreRevalidatedAfterDuplicateSnapshotsAndBackendEdits() throws {
        let backend = TenKDirectBackend(count: 0)
        let hub = TelegramSharedSubscriptionHub()
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        var snapshots: [Value] = []
        var deltas: [TelegramListDelta] = []
        let cancel = hub.subscribe(source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                                   onSnapshot: { snapshots.append($0) }, onDelta: { deltas.append($0) }, onComplete: {})
        defer { cancel() }
        let a: Value = ["id": 1, "name": "A"]
        let b: Value = ["id": 2, "name": "B"]
        let c: Value = ["id": 3, "name": "C"]
        let edit: Value = ["id": 1, "name": "Edited"]
        backend.pushSnapshot([a, b, c])
        backend.pushSnapshot([edit, b, c])
        backend.pushSnapshot([edit, b, c])
        backend.pushSnapshot([a, b, c])
        XCTAssertEqual(deltas.count, 2)
        XCTAssertEqual(deltas.last?.ops, [.update(key: 1, record: a, at: 0)])
        backend.pushOps([.insert(at: 3, record: b)])
        backend.pushSnapshot([edit, b, c, b])
        backend.pushSnapshot([a, b, c, b])
        XCTAssertEqual(deltas.count, 3)
        XCTAssertEqual(snapshots.suffix(2), [[edit, b, c, b], [a, b, c, b]])
        backend.pushPage(["items": [a, b, c], "more": true])
        backend.pushPage(["items": [edit, b, c], "more": true])
        XCTAssertEqual(deltas.last?.field, "items")
        backend.pushPage(["items": [edit, b, b], "more": false])
        backend.pushPage(["items": [a, b, b], "more": false])
        XCTAssertEqual(deltas.count, 4)
        XCTAssertEqual(snapshots.last, ["items": [a, b, b], "more": false])
    }

    func testSharedReadReplaysOperationsWithoutKeepingFallbackCaptures() throws {
        let backend = TenKDirectBackend(count: 0)
        let hub = TelegramSharedSubscriptionHub()
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        var last: Value?
        var received = 0
        func subscribe() -> () -> Void {
            hub.subscribe(source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                          onSnapshot: { last = $0 }, onDelta: { _ in received += 1 }, onComplete: {})
        }
        let cancel = subscribe()
        defer { cancel() }
        backend.pushSnapshot([["id": 1, "n": 0], ["id": 2]])
        weak var retained: NSObject?
        func push(_ index: Int) {
            let payload = NSObject()
            retained = payload
            backend.pushOps([.patch(key: 1, fields: ["n": .int(index)], at: 0)]) {
                withExtendedLifetime(payload) { .null }
            }
        }
        for i in 1...255 { push(i) }
        XCTAssertNil(retained)
        XCTAssertEqual(received, 255)
        push(256)
        backend.pushOps([.move(key: 2, to: 0, from: 1)])
        backend.pushOps([.remove(key: 2, at: 0), .insert(at: 1, record: ["id": 3])])
        let stop = subscribe()
        XCTAssertEqual(last, [["id": 1, "n": 256], ["id": 3]])
        stop()
        backend.pushPage(["items": [["id": 4]], "extra": [["id": 5]], "cursor": "x"])
        backend.pushField("items", [.patch(key: 4, fields: ["n": 1], at: 0)])
        backend.pushField("extra", [.insert(at: 1, record: ["id": 7])])
        backend.pushField("items", [.patch(key: 4, fields: ["n": 2], at: 0)])
        let stopPage = subscribe()
        XCTAssertEqual(last, ["items": [["id": 4, "n": 2]], "extra": [["id": 5], ["id": 7]], "cursor": "x"])
        stopPage()
    }

    func testTrackedIncrementalFallbackUsesTheAdmittedUpdate() throws {
        let backend = TenKDirectBackend(count: 2)
        let limits = TelegramReadLimits(updateBurst: 2, updatesPerSecond: 0.01, maxPayloadBytes: 16384)
        let libraries = TelegramReadLibrary.make(backend: backend, limits: limits, now: { 0 }, clockNow: { 0 })
        let document = try LoomCompiler.compile(loomFixture("TrackedIncrementalFallbackUsesTheAdmittedUpdate"), libraries: libraries, trust: .app)
        let view = LoomRuntime(document: document, libraries: libraries, trust: .app)
        view.activateSources()
        XCTAssertEqual(view.value(of: "messages"), .list(backend.messages))
        let second = Value.list([backend.messages[1]])
        backend.pushOps([.remove(key: .string("message:2:42:0:1"), at: 0)]) { second }
        XCTAssertEqual(view.value(of: "messages"), second)
        backend.pushSnapshot(backend.messages)
        XCTAssertEqual(view.value(of: "messages"), second)
        view.stopSources()
    }

    func testDeveloperErgonomicsCatalogAutocompleteErrorCodesAndFixtures() throws {
        XCTAssertEqual(TelegramAPICatalog.functions.count, TelegramReadSource.allCases.count + TelegramWriteOperation.allCases.count)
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

        let emptyEngine = TelegramMockFixtures.empty()
        XCTAssertTrue(emptyEngine.messages(in: "peer:2:42").isEmpty)
        let hvEngine = TelegramMockFixtures.highVolume(messageCount: 100)
        XCTAssertEqual(hvEngine.messages(in: "peer:2:42").count, 100)
    }

    func testScopedWriteGrantsAndScheduledMutePolicy() throws {
        let engine = TelegramMockFixtures.standard()
        let confirmer = TelegramMockConfirmer(approve: true)
        let writeLimits = TelegramWriteLimits(burst: 20, writesPerSecond: 20, minCooldownAfterCancel: 0)
        let source = try loomFixture("ScopedWriteGrantsAndScheduledMutePolicy")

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
        let source = try loomFixture("AsyncReadOverloadsFanOutAIRateLimitAndStructuredReadErrors")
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
        let source = try loomFixture("StructuredReadErrorOnBudgetExceeded")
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
