import XCTest
@testable import LocalAgent

final class LocalAgentHookDeliveryTests: LocalAgentTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hook-outbox-\(UUID().uuidString)", isDirectory: true)
        AIAssistantTestStorage.configure(directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var url: URL {
        return directory.appendingPathComponent("agent-hook-events.json")
    }

    private func delivery(_ id: String, created: Date = Date()) -> LocalAgentHookDelivery {
        return LocalAgentHookDelivery(id: id, event: "message_received", chat: 42, kind: "group", title: "Team", messages: [["id": 1, "from": "Ann", "text": "hi"]], created: created)
    }

    private func candidate(_ id: Int32, date: Int32, events: [LocalAgentAppHook.Event] = [.messageReceived]) -> LocalAgentHookCandidate {
        return LocalAgentHookCandidate(id: id, date: date, events: events, payload: ["id": Int(id), "from": "Ann", "text": "message \(id)"])
    }

    func testTheOutboxAndCursorsSurviveANewStore() {
        let first = LocalAgentHookStore(url: url)
        XCTAssertTrue(first.isFresh)
        first.commit([delivery("a"), delivery("b")], cursors: ["42": LocalAgentHookCursor(id: 10, kind: "group")])
        let second = LocalAgentHookStore(url: url)
        XCTAssertFalse(second.isFresh)
        XCTAssertEqual(second.current.outbox.map(\.id), ["a", "b"])
        XCTAssertEqual(second.current.cursors["42"]?.id, 10)
        XCTAssertEqual(second.next()?.messageList.first?["text"] as? String, "hi")
    }

    func testOnlyAnAcknowledgementRemovesADelivery() {
        let store = LocalAgentHookStore(url: url)
        store.commit([delivery("a"), delivery("b")])
        XCTAssertFalse(store.failed("a"))
        XCTAssertEqual(store.next()?.id, "a")
        XCTAssertEqual(store.next()?.attempts, 1)
        store.acknowledge("a")
        XCTAssertEqual(store.next()?.id, "b")
        XCTAssertEqual(LocalAgentHookStore(url: url).current.outbox.map(\.id), ["b"])
    }

    func testTheSameDeliveryIsQueuedOnceAndCursorsNeverGoBack() {
        let store = LocalAgentHookStore(url: url)
        store.commit([delivery("a")], cursors: ["42": LocalAgentHookCursor(id: 20, kind: "group")])
        store.commit([delivery("a")], cursors: ["42": LocalAgentHookCursor(id: 15, kind: "group")])
        XCTAssertEqual(store.current.outbox.count, 1)
        XCTAssertEqual(store.current.cursors["42"]?.id, 20)
    }

    func testTheOutboxDropsOnlyWhatIsTooOldOrOverTheLimit() {
        let now = Date()
        let store = LocalAgentHookStore(url: url, now: { now })
        let dropped = store.commit([delivery("old", created: now.addingTimeInterval(-LocalAgentHookStore.maximumAge - 60)), delivery("new", created: now)])
        XCTAssertEqual(dropped, 1)
        XCTAssertEqual(store.current.outbox.map(\.id), ["new"])
        let many = (0 ..< LocalAgentHookStore.maximumOutbox + 5).map { delivery("d\($0)", created: now) }
        store.commit(many)
        XCTAssertEqual(store.current.outbox.count, LocalAgentHookStore.maximumOutbox)
        XCTAssertEqual(store.current.outbox.last?.id, "d\(LocalAgentHookStore.maximumOutbox + 4)")
    }

    func testCatchUpSendsEveryIncomingMessageAfterTheCursorOnce() {
        let now = Date()
        let watch = LocalAgentHookWatch(id: 2, event: "message_received", chats: [42], since: now.addingTimeInterval(-3600))
        let date = Int32(now.timeIntervalSince1970) - 60
        let candidates = [candidate(9, date: date), candidate(10, date: date), candidate(11, date: date, events: []), candidate(12, date: date)]
        let planned = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Telegram macOS", candidates: candidates, watches: [watch], cursor: 9, top: 12, now: now)
        XCTAssertEqual(planned.deliveries.map(\.id), ["message_received:42:10-12"])
        XCTAssertEqual(planned.deliveries.first?.messageList.compactMap { $0["id"] as? Int }, [10, 12])
        XCTAssertEqual(planned.cursor, 12)
        let again = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Telegram macOS", candidates: candidates, watches: [watch], cursor: 12, top: 12, now: now)
        XCTAssertTrue(again.deliveries.isEmpty)
    }

    func testAFirstScanStartsWhenTheHookWasCreatedAndAtMostADayBack() {
        let now = Date()
        let created = now.addingTimeInterval(-1800)
        let watch = LocalAgentHookWatch(id: 2, event: "message_received", chats: [42], since: created)
        let before = Int32(created.timeIntervalSince1970) - 10
        let after = Int32(created.timeIntervalSince1970) + 10
        let planned = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Team", candidates: [candidate(5, date: before), candidate(6, date: after)], watches: [watch], cursor: nil, top: 6, now: now)
        XCTAssertEqual(planned.deliveries.first?.messageList.compactMap { $0["id"] as? Int }, [6])
        XCTAssertEqual(planned.cursor, 6)
        let ancient = LocalAgentHookWatch(id: 3, event: "message_received", chats: [42], since: now.addingTimeInterval(-5 * 24 * 3600))
        let old = Int32(now.timeIntervalSince1970 - LocalAgentHookCatchUp.maximumAge) - 100
        XCTAssertTrue(LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Team", candidates: [candidate(7, date: old)], watches: [ancient], cursor: nil, top: 7, now: now).deliveries.isEmpty)
        let empty = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Team", candidates: [], watches: [watch], cursor: nil, top: 30, now: now)
        XCTAssertEqual(empty.cursor, 30)
        let hole = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Team", candidates: [], watches: [watch], cursor: 20, top: 30, now: now)
        XCTAssertEqual(hole.cursor, 20)
    }

    func testEventsGoOnlyToHooksThatCoverThemAndBatchesStayBounded() {
        let now = Date()
        let date = Int32(now.timeIntervalSince1970) - 60
        let mentions = LocalAgentHookWatch(id: 1, event: "mention_received", chats: [42], since: now.addingTimeInterval(-60))
        let privateOnly = LocalAgentHookWatch(id: 4, event: "message_received", chats: nil, since: now.addingTimeInterval(-60))
        let group = (1 ... 45).map { candidate(Int32($0), date: date, events: $0 == 3 ? [.messageReceived, .mentionReceived] : [.messageReceived]) }
        let planned = LocalAgentHookCatchUp.plan(chat: 42, kind: "group", title: "Team", candidates: group, watches: [mentions, privateOnly], cursor: 0, top: 45, now: now)
        XCTAssertEqual(planned.deliveries.map(\.id), ["mention_received:42:3-3"])
        let direct = LocalAgentHookCatchUp.plan(chat: 7, kind: "private", title: "Ann", candidates: group, watches: [mentions, privateOnly], cursor: 0, top: 45, now: now)
        XCTAssertEqual(direct.deliveries.map(\.id), ["message_received:7:1-20", "message_received:7:21-40", "message_received:7:41-45"])
        XCTAssertTrue(LocalAgentHookCatchUp.plan(chat: 99, kind: "group", title: "Other", candidates: group, watches: [mentions, privateOnly], cursor: 0, top: 45, now: now).deliveries.isEmpty)
    }

    func testHookSyncKeepsKnownWatchesAndForgetsCursorsOfUncoveredChats() {
        let now = Date()
        let store = LocalAgentHookStore(url: url, now: { now })
        let created = now.addingTimeInterval(-600)
        let first = store.syncHooks([
            LocalAgentAppHook(id: 2, event: .messageReceived, title: "Bugs", chats: [42], created: created),
            LocalAgentAppHook(id: 5, event: .messageReceived, title: "DMs", chats: nil, created: created),
            LocalAgentAppHook(id: 6, event: .beforeSend, title: "Grammar", chats: nil, created: created),
        ])
        XCTAssertEqual(first.added.map(\.id), [2, 5])
        XCTAssertEqual(store.current.hooks.first { $0.id == 2 }?.since, created)
        XCTAssertEqual(store.current.hooks.first { $0.id == 5 }?.since, now, "a first sync doesn't replay every private chat")
        store.commit([], cursors: ["42": LocalAgentHookCursor(id: 3, kind: "group"), "7": LocalAgentHookCursor(id: 9, kind: "private"), "77": LocalAgentHookCursor(id: 9, kind: "group")])
        let second = store.syncHooks([
            LocalAgentAppHook(id: 2, event: .messageReceived, title: "Bugs", chats: [42], created: created),
            LocalAgentAppHook(id: 5, event: .messageReceived, title: "DMs", chats: nil, created: created),
        ])
        XCTAssertTrue(second.added.isEmpty)
        XCTAssertEqual(Set(store.current.cursors.keys), ["42", "7"])
        store.syncHooks([LocalAgentAppHook(id: 5, event: .messageReceived, title: "DMs", chats: nil, created: created)])
        XCTAssertEqual(Set(store.current.cursors.keys), ["7"])
    }

    func testHooksParseTheirCreationDate() {
        let hook = LocalAgentAppHook(["id": 2, "event": "message_received", "title": "Bugs", "chats": ["9660931708"], "created": "2026-11-05T21:23:17Z"])
        XCTAssertEqual(hook?.chats, [9660931708])
        XCTAssertEqual(hook?.created, ISO8601DateFormatter().date(from: "2026-11-05T21:23:17Z"))
    }
    func testEncryptedOutboxWaitsForUnlockWithoutLosingExistingDeliveries() throws {
        let store = LocalAgentHookStore(url: url)
        store.commit([delivery("original")])
        let before = try Data(contentsOf: url)
        XCTAssertNil(before.range(of: Data("Team".utf8)))
        AIAssistantEncryptedStorage.setLocked(true)
        let reopened = LocalAgentHookStore(url: url)
        XCTAssertFalse(reopened.isFresh)
        XCTAssertNil(reopened.next())
        reopened.acknowledge("original")
        XCTAssertEqual(try Data(contentsOf: url), before)
        AIAssistantEncryptedStorage.setLocked(false)
        XCTAssertEqual(reopened.next()?.id, "original")
        reopened.acknowledge("original")
        XCTAssertTrue(LocalAgentHookStore(url: url).current.outbox.isEmpty)
    }

    func testMalformedOutboxIsNeverReplacedWithAnEmptyStore() throws {
        let legacy = Data("{malformed private message".utf8)
        try legacy.write(to: url)
        let store = LocalAgentHookStore(url: url)
        XCTAssertFalse(store.isFresh)
        store.commit([delivery("new")])
        store.acknowledge("original")
        XCTAssertNil(store.next())
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: url), legacy)
    }

    func testLegacyOutboxRetainsMessagesAndCursorsThroughMigration() throws {
        var original = LocalAgentHookState()
        original.outbox = [delivery("original")]
        original.cursors = ["42": LocalAgentHookCursor(id: 8, kind: "group")]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let legacy = try encoder.encode(original)
        try legacy.write(to: url)
        let reopened = LocalAgentHookStore(url: url)
        XCTAssertEqual(reopened.current.outbox.first?.messageList.first?["text"] as? String, "hi")
        XCTAssertEqual(reopened.current.cursors["42"]?.id, 8)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: url), legacy)
        XCTAssertNotEqual(try Data(contentsOf: url), legacy)
    }

}
