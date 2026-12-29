import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomTelegramAPI
import XCTest

final class LoomTelegramAPITests: XCTestCase {
    private final class Backend: TelegramReadBackend {
        struct Request {
            let source: TelegramReadSource
            let arguments: TelegramReadArguments
            let emit: (Value) -> Void
            let complete: () -> Void
        }

        private let lock = NSLock()
        private var _requests: [Request] = []
        private var _disposed: [TelegramReadSource] = []
        var initial: [TelegramReadSource: Value] = [:]
        var onStart: ((TelegramReadSource, TelegramReadArguments, @escaping (Value) -> Void, @escaping () -> Void) -> Void)?

        var requests: [Request] {
            lock.lock()
            defer { lock.unlock() }
            return _requests
        }

        var disposed: [TelegramReadSource] {
            lock.lock()
            defer { lock.unlock() }
            return _disposed
        }

        func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                   emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
            lock.lock()
            _requests.append(Request(source: source, arguments: arguments, emit: emit, complete: complete))
            let initVal = initial[source]
            let handler = onStart
            lock.unlock()
            if let initVal { emit(initVal) }
            handler?(source, arguments, emit, complete)
            return { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self._disposed.append(source)
                self.lock.unlock()
            }
        }
    }

    private func runtime(_ source: String, backend: Backend, trust: LoomTrust = .app,
                         grants: Set<TelegramReadPermission> = [], limits: TelegramReadLimits = TelegramReadLimits(),
                         now: @escaping () -> TimeInterval = { 0 }) throws -> LoomRustSession {
        let libraries = TelegramReadLibrary.make(backend: backend, grants: grants, limits: limits, now: now)
        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: trust)
        runtime.activateSources()
        return runtime
    }

    func testNonTelegramDocumentHasZeroTelegramOverhead() throws {
        let plainSource = try loomFixture("NonTelegramDocumentHasZeroTelegramOverhead")
        let doc = try LoomCompiler.compile(plainSource, libraries: nil, trust: .user)
        let rt = LoomRustSession(document: doc, libraries: nil, trust: .user)
        rt.activateSources()
        XCTAssertEqual(rt.activeSubscriptions, 0)
        rt.set("count", 42)
        _ = rt.flush()
        XCTAssertEqual(rt.value(of: "count"), 42)
    }

    func testDeliveryAuditClassifications() {
        let all = TelegramReadSource.allCases
        let live = all.filter { $0.delivery == .live }
        let progressive = all.filter { $0.delivery == .progressive }
        let once = all.filter { $0.delivery == .once }
        let sync = all.filter { $0.delivery == .sync }
        XCTAssertEqual(all.count, live.count + progressive.count + once.count + sync.count)

        let upgradedLive: [TelegramReadSource] = [
            .chatsLastMessages, .chatsList, .callsCurrent, .stickersIsSaved, .stickersIsGifSaved,
            .botsRecentInline, .stickersSearchPacks, .stickersSearchEmojiPacks, .chatsFolders,
            .chatsUnreadPeerIds, .chatsLocalChannelIds, .chatsPinnedTopics,
            .chatsIsInCollapsedCommunity, .chatsCommunities,
        ]
        for source in upgradedLive {
            XCTAssertEqual(source.delivery, .live, "\(source.rawValue) must be live")
            XCTAssertTrue(source.isLive)
            XCTAssertFalse(source.once)
        }

        for source in [TelegramReadSource.chatsOnlineCount, .chatsSearchForumTopics] {
            XCTAssertEqual(source.delivery, .once, "\(source.rawValue) is a one-shot RPC")
            XCTAssertFalse(source.isLive)
            XCTAssertTrue(source.once)
            XCTAssertTrue(source.supportsAsync)
        }

        for source in [TelegramReadSource.messagesLoad, .stickersSearch, .stickersSearchEmoji,
                       .profileResolveUsername, .themesWallpapers] {
            XCTAssertEqual(source.delivery, .progressive, "\(source.rawValue) is progressive")
            XCTAssertFalse(source.isLive)
            XCTAssertFalse(source.once)
            XCTAssertTrue(source.supportsAsync)
        }
    }

    func testLiveChatUpdatesPushNewEditDeleteReactionAndReadState() throws {
        let backend = Backend()
        let view = try runtime(loomFixture("LiveChatUpdatesPushNewEditDeleteReactionAndReadState"), backend: backend)

        let req = try XCTUnwrap(backend.requests.first)
        XCTAssertEqual(req.source, .chatsLastMessages)

        let m1 = TelegramReadRecords.message(id: "message:2:42:0:10", peerId: "peer:2:42", text: "Hello", timestamp: 100, isIncoming: true, isRead: false)
        let m2 = TelegramReadRecords.message(id: "message:2:42:0:11", peerId: "peer:2:42", text: "Second", timestamp: 101, isIncoming: false, isRead: false)
        req.emit([m2, m1])
        XCTAssertEqual(view.value(of: "messages"), [m2, m1])

        let m3 = TelegramReadRecords.message(id: "message:2:42:0:12", peerId: "peer:2:42", text: "Brand new message", timestamp: 102, isIncoming: true, isRead: false)
        req.emit([m3, m2, m1])
        XCTAssertEqual(view.value(of: "messages"), [m3, m2, m1])

        let m2Edited = TelegramReadRecords.message(
            id: "message:2:42:0:11", peerId: "peer:2:42", text: "Second (updated)", timestamp: 101,
            isIncoming: false, isRead: true, isEdited: true, editedAt: 105,
            reactions: [TelegramReadRecords.reactionCount(reaction: TelegramReadRecords.reaction(kind: "emoji", value: "🔥"), count: 3, isSelected: true)]
        )
        req.emit([m3, m2Edited, m1])
        XCTAssertEqual(view.value(of: "messages"), [m3, m2Edited, m1])

        req.emit([m3, m2Edited])
        XCTAssertEqual(view.value(of: "messages"), [m3, m2Edited])

        view.stopSources()
        XCTAssertEqual(backend.disposed, [.chatsLastMessages])
        req.emit([m1])
        XCTAssertEqual(view.value(of: "messages"), [m3, m2Edited])
    }

    func testLiveRateLimitingCoalescesFloodAndDeliversFinalSnapshot() throws {
        let backend = Backend()
        var clock: TimeInterval = 0
        let limits = TelegramReadLimits(concurrent: 4, burst: 4, startsPerSecond: 4, updateBurst: 2, updatesPerSecond: 50)
        let view = try runtime(loomFixture("LiveRateLimitingCoalescesFloodAndDeliversFinalSnapshot"), backend: backend, limits: limits, now: { clock })

        let req = try XCTUnwrap(backend.requests.first)
        req.emit([["id": "m1", "text": "v1"]])
        req.emit([["id": "m1", "text": "v2"]])
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v2"]])

        for i in 3...20 {
            req.emit([["id": "m1", "text": .string("v\(i)")]])
        }
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v2"]])

        clock += 0.02
        let expectedFinal: Value = [["id": "m1", "text": "v20"]]
        let deadline = Date().addingTimeInterval(1.0)
        while view.value(of: "messages") != expectedFinal && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(view.value(of: "messages"), expectedFinal)

        for i in 21...30 {
            req.emit([["id": "m1", "text": .string("v\(i)")]])
        }
        view.stopSources()
        let afterStop = expectation(description: "cancelled timer does not deliver")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            afterStop.fulfill()
        }
        wait(for: [afterStop], timeout: 1.0)
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v20"]])
    }

    func testEveryNewRound2QueryWithMockedEngine() throws {
        let msgCursor = TelegramReadMessageCursor(
            messageId: try XCTUnwrap(TelegramReadMessageID("message:2:42:0:7")),
            timestamp: 1795310000
        ).string
        let chatCursor = TelegramReadChatCursor(
            peer: try XCTUnwrap(TelegramReadPeerID("peer:2:42")),
            pinIndex: nil,
            messageNamespace: 0,
            messageId: 7,
            timestamp: 1795310000
        ).string

        let cases: [(source: TelegramReadSource, arguments: [Value], payload: Value)] = [
            (.messagesInRange, ["peer:2:42", 1795305600, 1795391999, 25, .string(msgCursor)],
             ["items": [], "from": 1795305600, "to": 1795391999, "hasEarlier": false, "hasLater": false, "nextCursor": .null]),
            (.messagesForDay, ["peer:2:42", "2026-11-23", 14400, 20], ["date": "2026-11-23", "items": []]),
            (.messagesAround, ["peer:2:42", "message:2:42:0:7", 30], ["anchorId": "message:2:42:0:7", "items": [], "hasEarlier": true, "hasLater": true]),
            (.messagesPinned, ["peer:2:42", 10], TelegramReadRecords.page(items: [], hasEarlier: false)),
            (.messagesThread, ["peer:2:42", "99", 20], TelegramReadRecords.page(items: [], hasEarlier: false)),
            (.messagesThreadInfo, ["peer:2:42", "99"], ["title": "General", "unreadCount": 3]),
            (.messagesMedia, ["peer:2:42", "photos", 40], ["filter": "photos", "items": [], "hasEarlier": false, "hasLater": false, "nextCursor": .null]),
            (.messagesMediaCounts, ["peer:2:42"], ["photos": 12, "files": 4, "links": 9]),
            (.messagesUnseenCounters, ["peer:2:42"], TelegramReadRecords.unseenCounters(unreadMentions: 2, unreadReactions: 5, unreadPollVotes: 1)),
            (.messagesUnseenMentions, ["peer:2:42", 15], TelegramReadRecords.page(items: [], hasEarlier: false)),
            (.messagesUnseenReactions, ["peer:2:42", 15], TelegramReadRecords.page(items: [], hasEarlier: false)),
            (.messagesTop, ["peer:2:42"], ["id": "message:2:42:0:99", "text": "Latest"]),
            (.messagesGroup, ["message:2:42:0:7"], [["id": "message:2:42:0:7"], ["id": "message:2:42:0:8"]]),
            (.messagesByLink, ["https://t.me/telegram/123"], ["peer": ["id": "peer:2:1"], "message": ["id": "message:2:1:0:123"], "threadId": .null]),
            (.messagesActiveLiveLocations, [], []),
            (.messagesPeerLiveLocations, ["peer:2:42"], ["peer": .null, "messages": []]),
            (.messagesTranslationAvailability, ["peer:2:42"],
             TelegramReadRecords.translationAvailability(manualEnabled: true, autoEnabled: true, summaryEnabled: true, peerAutoTranslate: .bool(true), peerTranslationHidden: .bool(false))),
            (.messagesSummary, ["message:2:42:0:7"],
             TelegramReadRecords.messageSummary(messageId: "message:2:42:0:7", hasSummary: true, summaryText: "Short summary", summaryFromLang: "en", hasTranslation: false, translationText: nil, translationToLang: nil)),
            (.searchMessages, ["release", "files", "peer:2:42", 25, "s:1", "peer:0:9", 1700000000, 1800000000, "groups", 2],
             ["messages": [], "totalCount": 0, "isComplete": true, "nextCursor": .null]),
            (.searchHashtag, ["#swift", "peer:2:42", 20, "s:2"], ["messages": [], "totalCount": 0, "isComplete": true, "nextCursor": .null]),
            (.searchCount, ["hello", "links", "peer:2:42"], 14),
            (.searchChats, ["design", "channels"], [["id": "peer:2:42", "title": "Design"]]),
            (.searchGifs, ["cat", "next-1"], ["items": [], "nextCursor": "next-2"]),
            (.chatsFiltered, ["unread", .null, 25, .string(chatCursor)],
             ["items": [], "hasEarlier": false, "hasLater": false, "isLoading": false, "nextCursor": .null]),
            (.chatsFolderChats, [3, 20], ["items": [], "hasEarlier": false, "hasLater": false, "isLoading": false, "nextCursor": .null]),
            (.chatsUnreadSummary, [], ["unreadMessages": 12, "unreadChats": 4, "totalUnreadMessages": 30, "totalUnreadChats": 9]),
            (.chatsPeerUnread, ["peer:2:42"], ["peerId": "peer:2:42", "unreadCount": 4, "isUnread": true]),
            (.chatsThreads, ["peer:2:42", false], ["items": [], "isLoading": false]),
            (.chatsPinnedIds, ["root"], ["peer:2:42"]),
            (.chatsCommunitiesState, [], ["communityIds": []]),
            (.chatsMembers, ["peer:2:42", "admins", "ali", 10, 25],
             ["items": [TelegramReadRecords.member(peer: ["id": "peer:0:9"], role: "admin", rank: "Lead", joinedAt: 1700000000)], "hasMore": false, "nextOffset": .null]),
            (.profileInfo, ["peer:2:42"], ["peer": ["id": "peer:2:42"], "bio": "Design channel", "canViewStats": true]),
            (.profilePresence, ["peer:0:9"], TelegramReadRecords.presence(status: "online", isOnline: true, lastSeenAt: 1795310300)),
            (.profileCommonChats, ["peer:0:9", 30], ["peers": [], "count": 2, "isLoading": false, "canLoadMore": false]),
            (.contactsWithPresence, [], [["peer": ["id": "peer:0:9"], "presence": TelegramReadRecords.presence(status: "online", isOnline: true)]]),
            (.stickersSaved, [], []),
            (.stickersRecent, [], []),
            (.stickersSavedGifs, [], []),
            (.stickersFeaturedPacks, [], []),
            (.stickersEmojiCategories, ["status"], ["groups": []]),
            (.storiesPeerActive, ["peer:0:9"], ["peerId": "peer:0:9", "maxReadId": 5, "items": []]),
            (.storiesPeerPinned, ["peer:0:9"], ["items": [], "totalCount": 0, "isLoading": false, "hasMore": false]),
            (.storiesPeerArchive, ["peer:0:9"], ["items": [], "totalCount": 0, "isLoading": false, "hasMore": false]),
            (.storiesPeerStats, ["peer:0:9"], ["totalCount": 3, "unseenCount": 1, "hasUnseenCloseFriends": false, "hasLiveItems": false]),
            (.starsBalance, [], TelegramReadRecords.starsBalance(amount: "1250", nanos: 0, isPending: false, isLoading: false)),
            (.giftsPeer, ["peer:0:9", "unique", "value", 20], ["items": [], "count": 4, "isLoading": false, "hasMore": false]),
            (.giftsPeerCount, ["peer:0:9"], 4),
            (.callsHistory, ["missed", 20, .string(msgCursor)],
             TelegramReadRecords.page(items: [TelegramReadRecords.callItem(id: "message:0:9:0:4", peerId: "peer:0:9", peer: ["id": "peer:0:9"], timestamp: 1795300000, isIncoming: true, isVideo: false, duration: nil, discardReason: "missed", count: 1, messageIds: ["message:0:9:0:4"])], hasEarlier: false)),
            (.savedMessagesTags, [],
             [TelegramReadRecords.savedTag(reaction: TelegramReadRecords.reaction(kind: "emoji", value: "⭐"), title: "Important", count: 8)]),
            (.savedMessagesTagCounts, [], [["reaction": TelegramReadRecords.reaction(kind: "emoji", value: "⭐"), "count": 8]]),
            (.savedMessagesMessages, ["custom:9001", 20], TelegramReadRecords.page(items: [], hasEarlier: false)),
            (.statsCanView, ["peer:2:42"],
             ["peerId": "peer:2:42", "canViewStats": true, "isChannel": true, "isGroup": false, "isAdmin": true, "isCreator": false]),
            (.statsChannel, ["peer:2:42"], ["periodStart": 1794000000, "periodEnd": 1795000000, "followers": ["current": 5000.0, "previous": 4800.0]]),
            (.statsGroup, ["peer:2:43"], ["periodStart": 1794000000, "periodEnd": 1795000000, "members": ["current": 300.0, "previous": 290.0]]),
            (.statsMessage, ["message:2:42:0:7"], ["views": 1200, "forwards": 45, "reactions": 88, "interactionsGraphDelta": "3600"]),
        ]
        XCTAssertEqual(cases.count, 55)
        for spec in cases {
            let backend = Backend()
            backend.initial = [spec.source: spec.payload]
            let args = spec.arguments.map { value in
                if case let .string(text) = value { return "\"\(text)\"" }
                return value.isNull ? "nil" : value.text
            }
            let view = try runtime("""
            import telegram
            state out = nil from \(spec.source.rawValue)(\(args.joined(separator: ", ")))
            Text("")
            """, backend: backend)
            let req = try XCTUnwrap(backend.requests.first, "Missing request for \(spec.source.rawValue)")
            XCTAssertEqual(req.source, spec.source)
            XCTAssertEqual(req.arguments.rawValues, spec.arguments, spec.source.rawValue)
            for (index, value) in spec.arguments.enumerated() {
                switch spec.source.parameters[index].kind {
                case .peerId: XCTAssertEqual(req.arguments.peerId(index)?.string, value.asString)
                case .messageId: XCTAssertEqual(req.arguments.messageId(index)?.string, value.asString)
                case .dayDate: XCTAssertEqual(req.arguments.dayDate(index)?.string, value.asString)
                case .messageLink: XCTAssertEqual(req.arguments.messageLink(index)?.messageId, 123)
                default: break
                }
            }
            let expected = spec.source.isPaged ? TelegramReadPaging.normalized(spec.payload) : spec.payload
            XCTAssertEqual(view.value(of: "out"), expected, "Payload mismatch for \(spec.source.rawValue)")
            view.stopSources()
        }
    }

    func testNewPermissionCategoriesAreGatedIndependently() throws {
        let source = try loomFixture("NewPermissionCategoriesAreGatedIndependently")
        for (grant, expected) in [
            ("stars.read", TelegramReadSource.starsBalance),
            ("stats.read", TelegramReadSource.statsCanView),
            ("gifts.read", TelegramReadSource.giftsPeer),
            ("calls.read", TelegramReadSource.callsHistory),
        ] {
            let backend = Backend()
            let view = try runtime(source, backend: backend, trust: .user, grants: [TelegramReadPermission(rawValue: grant)])
            XCTAssertEqual(backend.requests.map(\.source), [expected])
            view.stopSources()
        }
    }

    func testNormalizedPagesShareStorageAndKeepCursorPrecedence() {
        let items = Value.list([.int(1), .int(2)])
        for cursor: String? in [nil, "older"] {
            let page = TelegramReadRecords.page(items: items, hasEarlier: cursor != nil, nextCursor: cursor)
            guard case let .record(original) = page,
                  case let .record(normalized) = TelegramReadPaging.normalized(page) else { return XCTFail() }
            XCTAssertEqual(original, normalized)
            XCTAssertTrue(normalized.sameStorage(as: original))
        }
        let input: Value = .record(["messages": items, "nextCursor": .null, "nextOffset": .int(7), "earlierCursor": .string("old")])
        guard case let .record(normalized) = TelegramReadPaging.normalized(input) else { return XCTFail() }
        XCTAssertEqual(normalized["nextCursor"], .string("o:7"))
        XCTAssertEqual(normalized["items"], items)
        XCTAssertEqual(normalized["hasEarlier"], .bool(true))
        XCTAssertEqual(normalized["hasLater"], .bool(false))
        let explicit: Value = .record(["items": items, "nextCursor": .string("original"), "nextOffset": .int(7), "hasEarlier": .bool(false)])
        guard case let .record(result) = TelegramReadPaging.normalized(explicit) else { return XCTFail() }
        XCTAssertEqual(result["nextCursor"], .string("original"))
        XCTAssertEqual(result["hasEarlier"], .bool(false))
        XCTAssertEqual(result["hasLater"], .bool(false))
    }

    func testNumericReadIdentifiersMatchTheirCanonicalStrings() {
        for namespace: Int32 in [.min, -1, 0, 1, 2, 3, .max] {
            for id: Int64 in [.min, -1, 0, 1, 0x00ff_ffff_ffff_ffff, 0x0100_0000_0000_0000, .max] {
                XCTAssertEqual(TelegramReadPeerID(validatingNamespace: namespace, id: id), TelegramReadPeerID("peer:\(namespace):\(id)"))
                XCTAssertEqual(TelegramReadMessageID(validatingPeerNamespace: namespace, peerId: id, namespace: 0, id: 1),
                               TelegramReadMessageID("message:\(namespace):\(id):0:1"))
            }
        }
        for namespace: Int32 in [-1, 0, 1, 2, 3, 8, 9, 10, 11, 15, 16] {
            for id: Int64 in [.min, -1, 0, 1, .max] {
                XCTAssertEqual(TelegramReadMediaID(validatingNamespace: namespace, id: id), TelegramReadMediaID("media:\(namespace):\(id)"))
            }
        }
        XCTAssertEqual(TelegramReadMediaID("media:5:-9223372036854775808")?.string, "media:5:-9223372036854775808")
    }

    func testCanonicalReadIdentifiersUseTheSameBoundsInsideCursors() throws {
        let largest = "72057594037927935"
        for peer in ["0:1", "1:9", "2:\(largest)"] {
            XCTAssertEqual(TelegramReadPeerID("peer:\(peer)")?.string, "peer:\(peer)")
            for id in ["0:1", "10:2147483647"] {
                let message = "message:\(peer):\(id)"
                XCTAssertEqual(TelegramReadMessageID(message)?.string, message)
                let token = "m:\(peer):\(id):2147483647"
                XCTAssertEqual(TelegramReadMessageCursor(token)?.string, token)
            }
        }
        for peer in ["3:7", "2:0", "-1:9", "2:72057594037927936", "2:999999999999999999999999", "1:+1", "00:1", "2:01", "1:４", "1:"] {
            XCTAssertNil(TelegramReadPeerID("peer:\(peer)"))
            XCTAssertNil(TelegramReadMessageID("message:\(peer):0:7"))
            XCTAssertNil(TelegramReadMessageCursor("m:\(peer):0:7:0"))
            XCTAssertNil(TelegramReadChatCursor("c:\(peer):-1:0:7:0"))
        }
        for id in ["0:0", "0:01", "0:-1", "0:2147483648", "0:7:", "2:1", "11:1", "+1:1", "0:1\u{301}"] {
            XCTAssertNil(TelegramReadMessageID("message:1:8:\(id)"))
            XCTAssertNil(TelegramReadMessageCursor("m:1:8:\(id):0"))
        }
        for pin in ["-1", "0", "10000"] {
            let token = "c:2:1:\(pin):10:0:0"
            XCTAssertEqual(TelegramReadChatCursor(token)?.string, token)
        }
        for fields in ["-2:0:1:0", "-0:0:1:0", "10001:0:1:0", "1:2:0:0", "1:0:1:0:", "1:0:1:-1", "1:0:1:2147483648"] {
            XCTAssertNil(TelegramReadChatCursor("c:2:1:\(fields)"))
        }
    }

    func testNewArgumentValidatorsAndCursorCodecs() throws {
        let leap = try XCTUnwrap(TelegramReadDayDate("2024-02-29"))
        XCTAssertEqual(leap.year, 2024)
        XCTAssertEqual(leap.month, 2)
        XCTAssertEqual(leap.day, 29)
        let utcRange = try XCTUnwrap(leap.timestampRange(tzOffset: 0))
        XCTAssertEqual(utcRange.to - utcRange.from, 86_399)
        let plus4 = try XCTUnwrap(leap.timestampRange(tzOffset: 14_400))
        XCTAssertEqual(plus4.from, utcRange.from - 14_400)
        for bad in ["2025-02-29", "2026-13-01", "2026-00-10", "1969-12-31", "2026-1-1", "not-a-date"] {
            XCTAssertNil(TelegramReadDayDate(bad), "Should reject \(bad)")
        }

        let mCursor = try XCTUnwrap(TelegramReadMessageCursor("m:2:42:0:7:1795310000"))
        XCTAssertEqual(mCursor.string, "m:2:42:0:7:1795310000")
        for bad in ["m:3:42:0:7:100", "m:2:42:2:7:100", "m:2:42:0:7:-1", "m:2:42:0:7", "bad"] {
            XCTAssertNil(TelegramReadMessageCursor(bad), "Should reject \(bad)")
        }

        let cCursor = try XCTUnwrap(TelegramReadChatCursor("c:2:42:-1:0:7:1795310000"))
        XCTAssertNil(cCursor.pinIndex)
        XCTAssertEqual(cCursor.string, "c:2:42:-1:0:7:1795310000")
        let pinnedCursor = try XCTUnwrap(TelegramReadChatCursor("c:2:42:3:0:7:1795310000"))
        XCTAssertEqual(pinnedCursor.pinIndex, 3)
        XCTAssertNil(TelegramReadChatCursor("c:3:42:-1:0:7:100"))

        let pubLink = try XCTUnwrap(TelegramReadMessageLink("https://t.me/telegram/123"))
        XCTAssertEqual(pubLink.target, .username("telegram"))
        XCTAssertEqual(pubLink.messageId, 123)
        XCTAssertNil(pubLink.threadId)

        let topicLink = try XCTUnwrap(TelegramReadMessageLink("t.me/my_forum/10/456?single"))
        XCTAssertEqual(topicLink.target, .username("my_forum"))
        XCTAssertEqual(topicLink.threadId, 10)
        XCTAssertEqual(topicLink.messageId, 456)

        let privLink = try XCTUnwrap(TelegramReadMessageLink("https://t.me/c/123456789/789"))
        XCTAssertEqual(privLink.target, .channelId(123456789))
        XCTAssertEqual(privLink.messageId, 789)

        for bad in ["https://evil.com/telegram/1", "t.me/ab/1", "t.me/telegram/0", "t.me/c/-1/5", "t.me/a b/1"] {
            XCTAssertNil(TelegramReadMessageLink(bad), "Should reject \(bad)")
        }

        let backend = Backend()
        let view = try runtime(loomFixture("NewArgumentValidatorsAndCursorCodecs"), backend: backend)
        XCTAssertTrue(backend.requests.isEmpty)
        for slot in ["a", "b", "c", "d", "e", "f", "g", "h"] {
            XCTAssertEqual(view.value(of: slot), Value.null)
        }
    }

    func testTrustAndCategoryAreBothRequiredAtRuntime() throws {
        let source = try loomFixture("TrustAndCategoryAreBothRequiredAtRuntime")
        let grants = Set([TelegramReadPermission(rawValue: "contacts.read")])
        for (trust, granted, expected) in [
            (LoomTrust.user, Set<TelegramReadPermission>(), [TelegramReadSource]()),
            (.untrusted, grants, []),
            (.user, grants, [.contactsList]),
            (.app, [], [.chatsList, .contactsList])
        ] {
            let backend = Backend()
            let view = try runtime(source, backend: backend, trust: trust, grants: granted)
            XCTAssertEqual(backend.requests.map(\.source), expected)
            XCTAssertEqual(view.activeSubscriptions, trust == .untrusted ? 0 : 2)
        }
        let declarations = LoomLibraries([TelegramReadLibrary.declaration])
        XCTAssertThrowsError(try LoomCompiler.compile(source, libraries: declarations, trust: .untrusted))
        XCTAssertNoThrow(try LoomCompiler.compile(source, libraries: declarations, trust: .user))
    }

    func testOneShotDisposesWithSynchronousFirstValueAndIgnoresFurtherValues() throws {
        let backend = Backend()
        backend.initial = [.messagesGet: "first"]
        let view = try runtime(loomFixture("OneShotDisposesWithSynchronousFirstValueAndIgnoresFurtherValues"), backend: backend)
        XCTAssertEqual(view.value(of: "message"), "first")
        XCTAssertEqual(backend.disposed, [.messagesGet])
        backend.requests.first?.emit("late")
        backend.requests.first?.complete()
        XCTAssertEqual(view.value(of: "message"), "first")
        view.stopSources()
        XCTAssertEqual(backend.disposed, [.messagesGet])
    }

    func testPrivateSpaceStatusDoesNotFinishAOneShot() throws {
        let backend = Backend()
        backend.initial = [.messagesGet: TelegramReadVisibility.suspended]
        let view = try runtime(loomFixture("OneShotDisposesWithSynchronousFirstValueAndIgnoresFurtherValues"), backend: backend)
        XCTAssertEqual(view.value(of: "message"), ["status": "suspended", "reason": "Hidden Chats is unlocked"])
        XCTAssertTrue(backend.disposed.isEmpty)
        backend.requests.first?.emit("ready")
        XCTAssertEqual(view.value(of: "message"), "ready")
        XCTAssertEqual(backend.disposed, [.messagesGet])
    }

    func testVisibilityPropagatesOnlyIdentityRemovalsAndKeepsVisibleStorage() throws {
        let policy = TelegramReadVisibility(hiddenPeerIds: ["peer:0:8"], isPrivate: false)
        let visible: LoomRecord = ["id": "message:2:42:0:7", "text": "hello", "peer": ["id": "peer:2:42"]]
        let hidden: Value = ["id": "peer:0:8"]
        let values: Value = [
            .record(visible), ["peerId": "peer:0:8"], ["messageId": "message:0:8:0:7"],
            ["peer": ["fromPeer": hidden]], ["fromPeer": ["peerId": "peer:0:8"]],
            ["id": hidden, "peer": "peer:0:8"], ["fromPeer": ["author": hidden]],
            ["id": "other", "m:0:8:0:7:5": "hidden", "story:0:8:1": 1, "c:0:8:-1:0:7:5": 1],
            ["reply": "message:0:8:0:7", "other": "message text"], .record(visible)
        ]
        let rows = try XCTUnwrap(policy.filterEventPayload(values, kind: .edit)?.asList)
        XCTAssertEqual(rows, [
            .record(visible), ["id": .null, "peer": .null], ["fromPeer": ["author": .null]],
            ["id": "other"], ["reply": .null, "other": "message text"], .record(visible)
        ])
        XCTAssertEqual(rows.filter { row in
            guard case let .record(record) = row else { return false }
            return record.sameStorage(as: visible)
        }.count, 2)
    }

    func testVisibilityReusesUntouchedRecordsAndRewritesOnlyFilteredBranches() throws {
        let policy = TelegramReadVisibility(hiddenPeerIds: ["peer:0:8"], isPrivate: false)
        let visible: LoomRecord = ["id": "message:2:42:0:7", "peer": ["id": "peer:2:42"], "text": "visible"]
        let untouched: LoomRecord = ["messages": [.record(visible)], "total": 1]
        guard case let .record(clean)? = policy.filterEventPayload(.record(untouched), kind: .newMessage) else {
            return XCTFail()
        }
        XCTAssertTrue(clean.sameStorage(as: untouched))

        let mixed: Value = [
            "peer:0:8": 2, "peer:0:9": 3, "author": ["id": "peer:0:8"],
            "messages": [
                ["id": "message:0:8:0:1"], .record(visible), ["fromPeer": ["peer": ["id": "peer:0:8"]]],
                ["replyToMessageId": "message:0:8:0:1"], "peer:3:7", .null, "ok"
            ]
        ]
        let filtered = policy.filterEventPayload(mixed, kind: .edit)
        XCTAssertEqual(filtered, [
            "peer:0:9": 3, "author": .null,
            "messages": [.record(visible), ["replyToMessageId": .null], .null, "ok"]
        ])
        guard case let .record(result)? = filtered,
              case let .record(first)? = result["messages"]?.asList?.first else {
            return XCTFail()
        }
        XCTAssertTrue(first.sameStorage(as: visible))
        XCTAssertEqual(policy.filterEventPayload(["unreadSummary": 7], kind: .chatListChange), ["unreadSummary": .null])
    }

    func testVisibilityFiltersMixedMessageIdsAndSearchResults() throws {
        let visibility = TelegramReadVisibility(hiddenPeerIds: ["peer:0:8"], isPrivate: false)
        let visible: Value = "message:2:42:0:7"
        let hidden: Value = "message:0:8:0:1"
        let load = TelegramReadSource.messagesLoad
        let arguments = try XCTUnwrap(TelegramReadArguments(load.parameters, [[visible, hidden]]))
        _ = visibility.start(load, arguments: arguments, emit: { _ in }, complete: {}) { arguments, _, _ in
            XCTAssertEqual(arguments.strings(0), [visible.text])
            return {}
        }

        let search = TelegramReadSource.messagesSearch
        let query = try XCTUnwrap(TelegramReadArguments(search.parameters, [.null, "review"]))
        _ = visibility.start(search, arguments: query, emit: { value in
            XCTAssertEqual(value, ["messages": [["id": visible, "author": .null]], "totalCount": .null, "isComplete": false])
        }, complete: {}) { _, emit, _ in
            emit(["messages": [["id": visible, "author": ["id": "peer:0:8", "title": "Hidden"]], ["id": hidden]],
                  "totalCount": 12, "isComplete": false])
            return {}
        }

        let recent = TelegramReadSource.messagesRecent
        XCTAssertEqual(recent.permission.rawValue, "messages.read")
        let recentArguments = try XCTUnwrap(TelegramReadArguments(recent.parameters, []))
        _ = visibility.start(recent, arguments: recentArguments, emit: { value in
            XCTAssertEqual(value, [["id": visible]])
        }, complete: {}) { _, emit, _ in
            emit([["id": visible], ["id": hidden], ["id": "message:3:1:2:7", "peerId": "peer:3:1"]])
            return {}
        }
    }

    func testRoundTwoVisibilityFiltersSearchAndWithholdsCrossChatAggregates() throws {
        let policy = TelegramReadVisibility(hiddenPeerIds: ["peer:2:8"], isPrivate: false)
        let hiddenMessage: Value = ["id": "message:2:8:0:1", "text": "Hidden"]
        let visibleMessage: Value = ["id": "message:2:42:0:7", "replyToMessageId": "message:2:8:0:1", "text": "Visible"]
        let payload: Value = ["messages": [hiddenMessage, visibleMessage], "totalCount": 12, "isComplete": false, "nextCursor": "s:2"]
        let filteredMessage: Value = ["id": "message:2:42:0:7", "replyToMessageId": .null, "text": "Visible"]
        let searches: [(TelegramReadSource, [Value], Value)] = [
            (.searchMessages, ["review"], .null),
            (.searchHashtag, ["review"], .null),
            (.searchMessages, ["review", "all", "peer:2:42"], 12),
            (.searchHashtag, ["review", "peer:2:42"], 12),
        ]
        for (source, values, total) in searches {
            let arguments = try XCTUnwrap(TelegramReadArguments(source.parameters, values))
            _ = policy.start(source, arguments: arguments, emit: { value in
                XCTAssertEqual(value, ["messages": [filteredMessage], "totalCount": total, "isComplete": false, "nextCursor": "s:2"])
            }, complete: {}) { _, emit, _ in
                emit(payload)
                return {}
            }
        }

        let blocked: [(TelegramReadSource, [Value])] = [
            (.chatsUnreadSummary, []),
            (.savedMessagesTagCounts, []),
            (.searchCount, ["review"]),
            (.searchCount, ["review", "all", "peer:2:8"]),
            (.chatsFiltered, ["all", .null, 30, "c:2:8:-1:0:1:100"]),
            (.callsHistory, ["all", 30, "m:2:8:0:1:100"]),
            (.messagesByLink, ["https://t.me/c/8/1"]),
            (.profileFindChannel, ["8"]),
        ]
        for (source, values) in blocked {
            let arguments = try XCTUnwrap(TelegramReadArguments(source.parameters, values))
            var received: [Value] = []
            _ = policy.start(source, arguments: arguments, emit: { received.append($0) }, complete: {}) { _, _, _ in
                XCTFail("Unexpected read for \(source)")
                return {}
            }
            XCTAssertEqual(received, [.null], source.rawValue)
        }

        let source = TelegramReadSource.callsHistory
        let arguments = try XCTUnwrap(TelegramReadArguments(source.parameters, []))
        let hiddenCursor: Value = "m:2:8:0:1:100"
        _ = policy.start(source, arguments: arguments, emit: { value in
            XCTAssertEqual(value, ["items": [["id": "message:2:42:0:7"]], "nextCursor": .null])
        }, complete: {}) { _, emit, _ in
            emit(["items": [hiddenMessage, ["id": "message:2:42:0:7"]], "nextCursor": hiddenCursor])
            return {}
        }
    }

    func testSuspensionDiscardsBufferedSnapshotsAndLiveReadResumes() throws {
        let backend = Backend()
        let limits = TelegramReadLimits(updateBurst: 1, updatesPerSecond: 20)
        let view = try runtime(loomFixture("SuspensionDiscardsBufferedSnapshotsAndLiveReadResumes"), backend: backend, limits: limits)
        let request = try XCTUnwrap(backend.requests.first)
        request.emit("visible")
        request.emit("queued before visibility change")
        request.emit(TelegramReadVisibility.invalidated)
        request.emit(TelegramReadVisibility.suspended)
        XCTAssertEqual(view.value(of: "chats"), TelegramReadVisibility.suspended)

        let suspended = expectation(description: "suspension remains after the coalescing window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            XCTAssertEqual(view.value(of: "chats"), TelegramReadVisibility.suspended)
            request.emit(TelegramReadVisibility.cleared)
            XCTAssertEqual(view.value(of: "chats"), .null)
            request.emit("refreshed")
            suspended.fulfill()
        }
        wait(for: [suspended], timeout: 2)

        let resumed = expectation(description: "live updates resume")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            XCTAssertEqual(view.value(of: "chats"), "refreshed")
            resumed.fulfill()
        }
        wait(for: [resumed], timeout: 2)
        XCTAssertTrue(backend.disposed.isEmpty)
    }

    func testEmptyOneShotClearsPreviousResultAndReleasesBudget() throws {
        let backend = Backend()
        let view = try runtime(loomFixture("EmptyOneShotClearsPreviousResultAndReleasesBudget"), backend: backend, limits: .init(concurrent: 1))
        backend.requests.first?.complete()
        XCTAssertEqual(view.value(of: "message"), Value.null)
        view.set("selected", "message:2:42:0:8")
        _ = view.flush()
        XCTAssertEqual(backend.requests.count, 2)
    }

    func testStreamDisposesOnRestartAndRuntimeDeinit() throws {
        let backend = Backend()
        var view: LoomRustSession? = try runtime(loomFixture("StreamDisposesOnRestartAndRuntimeDeinit"), backend: backend)
        weak var weakRuntime: LoomRustSession?
        weakRuntime = view
        view?.set("selected", "peer:2:43")
        _ = view?.flush()
        XCTAssertEqual(backend.disposed, [.chatsLastMessages])
        backend.requests.first?.emit("old")
        XCTAssertEqual(view?.value(of: "messages"), [])
        backend.requests.last?.emit("current")
        XCTAssertEqual(view?.value(of: "messages"), "current")
        view = nil
        XCTAssertNil(weakRuntime)
        XCTAssertEqual(backend.disposed, [.chatsLastMessages, .chatsLastMessages])
        backend.requests.last?.emit("late")
    }

    func testSharedReadKeyedEditsKeepSnapshotAndReplaySemantics() throws {
        let backend = Backend()
        let hub = TelegramSharedSubscriptionHub()
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        var snapshots: [Value] = []
        var deltas: [TelegramListDelta] = []
        func subscribe() -> () -> Void {
            hub.subscribe(
                source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                onSnapshot: { snapshots.append($0) }, onDelta: { deltas.append($0) }, onComplete: {}
            )
        }
        let cancel = subscribe()
        defer { cancel() }
        let send = try XCTUnwrap(backend.requests.first?.emit)
        let a: Value = ["id": 1, "name": "A", "rank": 1]
        let b: Value = ["id": 2, "name": "B", "rank": 2]
        let c: Value = ["id": 3, "name": "C", "rank": 3]
        let edited: Value = ["id": 2, "name": "New", "rank": 2]
        let page: Value = ["items": [a, b, c], "more": true]
        let next: Value = ["items": [a, edited, c], "more": true]
        send(page)
        send(page)
        send(next)
        XCTAssertEqual(snapshots, [page, page])
        XCTAssertEqual(deltas.count, 1)
        let delta = try XCTUnwrap(deltas.first)
        XCTAssertEqual(delta.field, "items")
        XCTAssertEqual(delta.ops, [.patch(key: 2, fields: ["name": "New"], at: 1)])
        XCTAssertEqual(delta.fallbackSnapshot?(), next)
        let stopReplay = subscribe()
        stopReplay()
        XCTAssertEqual(snapshots.last, next)
        let metadata: Value = ["items": [a, edited, c], "more": false]
        send(metadata)
        XCTAssertEqual(snapshots.last, metadata)
        send([a, b, c])
        send([a, b, b])
        send([a, edited, b])
        send([a, b, c])
        send([a, ["name": "missing"], c])
        send([a, b, c])
        XCTAssertEqual(deltas.count, 1)
        send([a, c])
        XCTAssertEqual(deltas.last?.ops, [.remove(key: 2, at: 1)])
        send([c, a])
        XCTAssertEqual(deltas.last?.ops.count, 1)
        XCTAssertEqual(deltas.last?.fallbackSnapshot?(), [c, a])
        XCTAssertEqual(hub.metrics.incrementalOpsDelivered, 3)
    }

    func testSharedReadCompletionDisposesExactlyOnceAndReleasesSubscribers() throws {
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        for synchronous in [false, true] {
            let backend = Backend()
            if synchronous { backend.onStart = { _, _, _, complete in complete() } }
            let hub = TelegramSharedSubscriptionHub()
            var completions = 0
            var probe: NSObject? = NSObject()
            weak var weakProbe = probe
            let cancel = hub.subscribe(
                source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                onSnapshot: { [probe] _ in XCTAssertNotNil(probe) }, onDelta: { _ in },
                onComplete: { completions += 1 }
            )
            probe = nil
            let request = try XCTUnwrap(backend.requests.first)
            request.complete()
            request.emit([])
            cancel()
            XCTAssertEqual(completions, 1)
            XCTAssertEqual(hub.metrics.activeUpstreamCount, 0)
            XCTAssertEqual(backend.disposed, [.contactsList])
            XCTAssertNil(weakProbe)
        }
    }

    func testDroppingSharedHubStopsEachReadOnce() throws {
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        let backend = Backend()
        var hub: TelegramSharedSubscriptionHub? = TelegramSharedSubscriptionHub()
        var cancels: [() -> Void] = []
        for _ in 0..<4 {
            cancels.append(hub!.subscribe(
                source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                onSnapshot: { _ in XCTFail() }, onDelta: { _ in XCTFail() }, onComplete: { XCTFail() }
            ))
        }
        XCTAssertEqual(backend.requests.count, 1)
        hub = nil
        backend.requests.first?.emit([])
        cancels.forEach { $0() }
        XCTAssertEqual(backend.disposed, [.contactsList])
    }

    func testOldSharedReadCannotCancelOrPublishToReplacement() throws {
        let arguments = try XCTUnwrap(TelegramReadArguments([], []))
        let backend = Backend()
        let hub = TelegramSharedSubscriptionHub()
        var received: [Value] = []
        func subscribe() -> () -> Void {
            hub.subscribe(
                source: .contactsList, rawArgs: [], arguments: arguments, backend: backend,
                onSnapshot: { received.append($0) }, onDelta: { _ in XCTFail() }, onComplete: {}
            )
        }
        let cancelFirst = subscribe()
        backend.requests[0].complete()
        let cancelSecond = subscribe()
        cancelFirst()
        backend.requests[0].emit("stale")
        backend.requests[0].complete()
        backend.requests[1].emit("new")
        XCTAssertEqual(received, ["new"])
        XCTAssertEqual(hub.metrics.activeSubscriberCount, 1)
        cancelSecond()
        XCTAssertEqual(backend.disposed.count, 2)
    }

    func testQueuedPublishIsDiscardedAfterSourceStops() throws {
        let backend = Backend()
        let view = try runtime(loomFixture("QueuedPublishIsDiscardedAfterSourceStops"), backend: backend)
        let emit = try XCTUnwrap(backend.requests.first?.emit)
        let queued = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            emit("late")
            queued.signal()
        }
        XCTAssertEqual(queued.wait(timeout: .now() + 1), .success)
        view.stopSources()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(view.value(of: "contacts"), [])
        XCTAssertEqual(backend.disposed, [.contactsList])
    }

    func testPayloadChargeCountsEveryNodeAndUTF8ByteAtTheLimit() {
        let payload: Value = .record([
            "é": .list([.string("🍎"), .null, .record([:]), .list([])]),
            "aa": .record(["数": .int(1)])
        ])
        let bytes = 8 * 32 + 2 + 4 + 2 + 3
        XCTAssertEqual(TelegramValueSizer.estimateBytes(payload, limit: bytes), bytes)
        XCTAssertEqual(TelegramValueSizer.estimateBytes(payload, limit: bytes + 1), bytes)
        XCTAssertNil(TelegramValueSizer.estimateBytes(payload, limit: bytes - 1))
        var deep: Value = .null
        for _ in 0..<24 {
            deep = .record(["k": deep])
        }
        XCTAssertEqual(TelegramValueSizer.estimateBytes(deep, limit: 1024), 25 * 32 + 24)
        XCTAssertNil(TelegramValueSizer.estimateBytes(.list([deep]), limit: 1024))
    }

    func testTrackedSharedReadSpendsOneUpdatePerEditAndSkipsUnusedDeltas() throws {
        let backend = Backend()
        let hub = TelegramSharedSubscriptionHub()
        let tracker = TelegramPluginMemoryTracker(maxPayloadBytes: 4096, maxRetainedBytes: 8192)
        let limits = TelegramReadLimits(updateBurst: 2, updatesPerSecond: 0.01)
        func start(_ memory: TelegramPluginMemoryTracker?) throws -> LoomRustSession {
            let libraries = TelegramReadLibrary.make(backend: backend, sharedHub: hub, memoryTracker: memory, limits: limits, now: { 0 })
            let document = try LoomCompiler.compile(loomFixture("QueuedPublishIsDiscardedAfterSourceStops"), libraries: libraries, trust: .app)
            let view = LoomRustSession(document: document, libraries: libraries, trust: .app)
            view.activateSources()
            return view
        }
        let tracked = try start(tracker)
        let send = try XCTUnwrap(backend.requests.first?.emit)
        let first: Value = [["id": 1, "name": "A"], ["id": 2, "name": "B"]]
        let second: Value = [["id": 1, "name": "Ada"], ["id": 2, "name": "B"]]
        send(first)
        send(second)
        XCTAssertEqual(tracked.value(of: "contacts"), second)
        XCTAssertEqual(tracker.stats.retainedBytes, TelegramValueSizer.estimateBytes(second, limit: 4096))
        XCTAssertEqual(hub.metrics.incrementalOpsDelivered, 0)
        XCTAssertEqual(hub.metrics.fullSnapshotsDelivered, 2)
        let plain = try start(nil)
        XCTAssertEqual(backend.requests.count, 1)
        XCTAssertEqual(plain.value(of: "contacts"), second)
        send(first)
        XCTAssertEqual(hub.metrics.incrementalOpsDelivered, 1)
        XCTAssertEqual(hub.metrics.fullSnapshotsDelivered, 4)
        XCTAssertEqual(tracked.value(of: "contacts"), second)
        XCTAssertEqual(plain.value(of: "contacts"), first)
        tracked.stopSources()
        plain.stopSources()
        XCTAssertEqual(tracker.stats.retainedBytes, 0)
        XCTAssertEqual(hub.metrics.activeUpstreamCount, 0)
    }

    func testReplacingLivePayloadReleasesOnlyItsOwnMemoryCharge() throws {
        for replacement in [Value.null, TelegramReadVisibility.suspended, TelegramReadVisibility.cleared] {
            let backend = Backend()
            let tracker = TelegramPluginMemoryTracker(maxPayloadBytes: 64, maxRetainedBytes: 96)
            let libraries = TelegramReadLibrary.make(backend: backend, memoryTracker: tracker)
            let document = try LoomCompiler.compile(loomFixture("ReplacingLivePayloadReleasesOnlyItsOwnMemoryCharge"), libraries: libraries, trust: .app)
            let view = LoomRustSession(document: document, libraries: libraries, trust: .app)
            view.activateSources()
            let contacts = try XCTUnwrap(backend.requests.first { $0.source == .contactsList })
            let chats = try XCTUnwrap(backend.requests.first { $0.source == .chatsList })
            let value = Value.string(String(repeating: "a", count: 32))
            contacts.emit(value)
            chats.emit([])
            contacts.emit(TelegramReadVisibility.invalidated)
            XCTAssertEqual(view.value(of: "contacts"), value)
            XCTAssertEqual(tracker.stats.retainedBytes, 96)
            contacts.emit(replacement)
            XCTAssertEqual(view.value(of: "contacts"), replacement == TelegramReadVisibility.cleared ? .null : replacement)
            XCTAssertEqual(tracker.stats.retainedBytes, 32)
            chats.emit(value)
            XCTAssertEqual(view.value(of: "chats"), value)
            contacts.emit([])
            XCTAssertEqual(tracker.stats.retainedBytes, 96)
            XCTAssertEqual(tracker.stats.rejections, 0)
            XCTAssertTrue(backend.disposed.isEmpty)
            view.stopSources()
            XCTAssertEqual(tracker.stats.retainedBytes, 0)
        }
    }

    func testAsyncSearchReleasesItsBudgetWithoutReleasingLiveReads() throws {
        let backend = Backend()
        backend.initial = [.contactsList: [], .searchCount: .int(7)]
        let tracker = TelegramPluginMemoryTracker(maxPayloadBytes: 32, maxRetainedBytes: 64)
        let libraries = TelegramReadLibrary.make(backend: backend, memoryTracker: tracker)
        let document = try LoomCompiler.compile(loomFixture("AsyncSearchReleasesItsBudgetWithoutReleasingLiveReads"), libraries: libraries, trust: .app)
        let view = LoomRustSession(document: document, libraries: libraries, trust: .app)
        view.activateSources()
        XCTAssertEqual(tracker.stats.retainedBytes, 32)
        for _ in 0..<4 {
            XCTAssertTrue(view.handle("search"))
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            _ = view.flush()
            XCTAssertEqual(view.value(of: "hits"), .int(7))
            XCTAssertEqual(tracker.stats.retainedBytes, 32)
        }
        XCTAssertEqual(backend.disposed, Array(repeating: .searchCount, count: 4))
        XCTAssertEqual(tracker.stats.peakBytes, 64)
        XCTAssertEqual(tracker.stats.rejections, 0)
        view.stopSources()
        XCTAssertEqual(tracker.stats.retainedBytes, 0)
    }

    func testSourceBudgetRefillsAndIsPerLibrarySession() throws {
        let source = try loomFixture("SourceBudgetRefillsAndIsPerLibrarySession")
        var time: TimeInterval = 0
        let limits = TelegramReadLimits(concurrent: 1, burst: 2, startsPerSecond: 1)
        let backend = Backend()
        let view = try runtime(source, backend: backend, limits: limits, now: { time })
        XCTAssertEqual(backend.requests.map(\.source), [.chatsList])
        view.set("selected", "archive")
        _ = view.flush()
        view.set("selected", "root")
        _ = view.flush()
        XCTAssertEqual(backend.requests.count, 2)
        time += 1
        view.set("selected", "archive")
        _ = view.flush()
        XCTAssertEqual(backend.requests.count, 3)
        let other = try runtime(source, backend: backend, limits: limits, now: { time })
        XCTAssertEqual(backend.requests.count, 4)
        other.stopSources()
    }

    func testRejectsIllTypedOversizedAndSecretArguments() throws {
        let backend = Backend()
        let view = try runtime(loomFixture("RejectsIllTypedOversizedAndSecretArguments"), backend: backend)
        XCTAssertTrue(backend.requests.isEmpty)
        for slot in ["a", "b", "c", "d", "e", "f"] {
            XCTAssertEqual(view.value(of: slot), Value.null)
        }
    }

    func testRecordFixtures() {
        let entity = TelegramReadRecords.messageEntity(kind: "code", offset: 1, length: 9, url: "url", peerId: "peer:1:5", language: "en")
        XCTAssertEqual(entity, ["kind": "code", "offset": 1, "length": 9, "url": "url", "peerId": "peer:1:5", "language": "en"])
        let name = String(repeating: "💬", count: 256)
        let file = TelegramReadRecords.media(kind: "file", id: "media:1:5", resourceId: "r", image: "i", mimeType: "audio/mpeg",
                                             representations: ["small"], fileKind: "audio", fileName: name + "x", duration: 7)
        XCTAssertEqual(file, ["kind": "file", "id": "media:1:5", "resourceId": "r", "image": "i", "mimeType": "audio/mpeg",
                              "representations": ["small"], "fileKind": "audio", "fileName": .string(name), "duration": 7])
        XCTAssertEqual(TelegramReadRecords.media(kind: "file", id: .null, resourceId: nil, image: nil),
                       ["kind": "file", "id": .null, "resourceId": .null, "image": .null, "mimeType": .null,
                        "representations": [], "fileKind": "document", "fileName": .null, "duration": .null])
        let peer = TelegramReadRecords.peer(id: "peer:2:42", kind: "group", title: "Design")
        XCTAssertEqual(peer, ["id": "peer:2:42", "kind": "group", "title": "Design", "username": .null, "avatars": []])
        let photo = TelegramReadRecords.media(kind: "photo", id: "media:0:3", resourceId: "resource-3", image: "photo:42_0_7")
        XCTAssertEqual(photo, ["kind": "photo", "id": "media:0:3", "resourceId": "resource-3", "image": "photo:42_0_7", "mimeType": .null, "representations": []])
        let reaction = TelegramReadRecords.reaction(kind: "custom", value: "7001")
        let rc = TelegramReadRecords.reactionCount(reaction: reaction, count: 4, isSelected: true)
        XCTAssertEqual(rc, ["reaction": ["kind": "custom", "value": "7001"], "count": 4, "isSelected": true])
        let message = TelegramReadRecords.message(id: "m", peerId: "p", author: peer, text: "text", timestamp: 1, isIncoming: false,
                                                  media: [file], isEdited: true, isPinned: true, reactions: [rc],
                                                  hasSummary: true, entities: [entity], webPage: "url", replyToAuthorId: "a")
        XCTAssertEqual(message, [
            "id": "m", "peerId": "p", "author": peer, "text": "text", "timestamp": 1, "isIncoming": false,
            "isRead": false, "isEdited": true, "editedAt": .null, "isPinned": true, "replyToMessageId": .null,
            "threadId": .null, "replyCount": 0, "groupingKey": .null, "views": .null, "forwards": .null,
            "reactions": [rc], "hasTranslation": false, "hasSummary": true, "media": [file],
            "entities": [entity], "webPage": "url", "replyToAuthorId": "a"
        ])
        XCTAssertEqual(TelegramReadRecords.chat(
            id: "peer:2:42", peerId: "peer:2:42", peer: peer, title: nil, lastMessageTimestamp: 123,
            unreadCount: 1, isUnread: true, isMuted: false, isPinned: true, isForum: true,
            unreadMentionCount: 2, unreadReactionCount: 3, unreadPollVoteCount: 1, cursor: "c:2:42:0:0:7:123"
        ), [
            "id": "peer:2:42", "peerId": "peer:2:42", "peer": peer, "title": .null, "lastMessageTimestamp": 123,
            "unreadCount": 1, "isUnread": true, "isMuted": false, "isPinned": true, "isForum": true,
            "unreadMentionCount": 2, "unreadReactionCount": 3, "unreadPollVoteCount": 1, "cursor": "c:2:42:0:0:7:123",
        ])
        XCTAssertEqual(TelegramReadRecords.pack(id: "pack:0:6", title: "Birds", name: "birds_pack", count: 3),
                       ["id": "pack:0:6", "title": "Birds", "name": "birds_pack", "count": 3])
        XCTAssertEqual(TelegramReadRecords.gift(kind: "collectible", id: "9", title: "Rose", media: photo, slug: "rose-1", number: 1),
                       ["kind": "collectible", "id": "9", "title": "Rose", "media": photo, "slug": "rose-1", "number": 1,
                        "stars": .null, "convertStars": .null, "availabilityRemains": .null, "availabilityTotal": .null, "soldOut": false])
    }

    func testTelegramReadLibraryCompletionAndDocumentation() {
        let backend = Backend()
        XCTAssertEqual(TelegramReadLibrary.make(backend: backend).unimplemented, [])
        XCTAssertTrue(backend.requests.isEmpty)
        let decl = TelegramReadLibrary.declaration
        XCTAssertEqual(
            decl.functions.count,
            TelegramReadSource.allCases.count + TelegramReadSource.allCases.filter(\.supportsAsync).count + TelegramWriteOperation.allCases.count
        )
        for fn in decl.functions {
            XCTAssertFalse(fn.summary.isEmpty, fn.name)
            let write = TelegramWriteOperation(rawValue: fn.name)
            if write != nil {
                XCTAssertEqual(fn.kind, .async, fn.name)
            } else if let src = TelegramReadSource(rawValue: fn.name) {
                XCTAssertTrue(fn.kind == .source || (src.supportsAsync && fn.kind == .async), fn.name)
            }
            if write != .undo { XCTAssertNotNil(fn.permission, fn.name) }
            XCTAssertNotNil(fn.returnType, fn.name)
            XCTAssertEqual(fn.parameters.count, fn.parameterTypes.count, fn.name)
        }

        var userData = LoomCompletionData(libraries: [decl], trust: .user)
        userData.hints = .telegram
        let registryNames = Set(LoomCompletion.browserSections(source: "", data: userData, filter: .libraries)
            .flatMap(\.items).map(\.qualifiedName))
        XCTAssertEqual(registryNames, Set(TelegramReadSource.allCases.map(\.rawValue))
            .union(TelegramWriteOperation.allCases.map(\.rawValue)))
        let threadSource = "import telegram\nstate thread = nil from telegram.messages.thr"
        let threadItems = LoomCompletion.complete(threadSource, cursor: threadSource.utf16.count, data: userData).items
        XCTAssertEqual(threadItems.first { $0.label == "thread" }?.kind, .source)
        XCTAssertEqual(threadItems.first { $0.label == "threadInfo" }?.permission, "messages.read")
        let mediaSource = "import telegram\nstate media = nil from telegram.messages.media(peerId: \"peer:2:42\", filter: \"ph"
        XCTAssertEqual(LoomCompletion.complete(mediaSource, cursor: mediaSource.utf16.count, data: userData).items.map(\.label), ["photos"])
        let groupsSrc = "import telegram\nstate c = telegram."
        let groups = LoomCompletion.complete(groupsSrc, cursor: (groupsSrc as NSString).length, data: userData).items
        XCTAssertTrue(groups.contains { $0.label == "chats" && $0.kind == .library && $0.retriggerCompletion })
        XCTAssertTrue(groups.contains { $0.label == "messages" })
        XCTAssertTrue(groups.contains { $0.label == "stickers" })

        let chatsSrc = "import telegram\nstate c = telegram.chats."
        let chatItems = LoomCompletion.complete(chatsSrc, cursor: (chatsSrc as NSString).length, data: userData).items
        let listItem = chatItems.first { $0.label == "list" }
        XCTAssertEqual(listItem?.kind, .source)
        XCTAssertEqual(listItem?.permission, "chats.read")
        XCTAssertNotNil(listItem?.doc?.returnShape)
        XCTAssertFalse(listItem?.doc?.example?.isEmpty ?? true)

        let untrustedData = LoomCompletionData(libraries: [decl], trust: .untrusted)
        XCTAssertTrue(LoomCompletion.complete(chatsSrc, cursor: (chatsSrc as NSString).length, data: untrustedData).items.isEmpty)

        let docSrc = "import telegram\nstate c = telegram.chats.list(limit: 20)"
        let offset = (docSrc as NSString).range(of: "telegram.chats.list").location + 16
        let resolved = LoomCompletion.documentation(docSrc, at: offset, data: userData)
        XCTAssertEqual(resolved?.1.qualifiedName, "telegram.chats.list")
        XCTAssertEqual(resolved?.1.permission, "chats.read")
        XCTAssertTrue(resolved?.1.formattedDocumentation.contains("chats.read") ?? false)
    }
}
