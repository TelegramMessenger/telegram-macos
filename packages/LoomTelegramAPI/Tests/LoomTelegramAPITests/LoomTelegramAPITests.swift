import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomTelegramAPI
import XCTest
import LoomTelegramLab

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
                         now: @escaping () -> TimeInterval = { 0 }) throws -> LoomRuntime {
        let libraries = TelegramReadLibrary.make(backend: backend, grants: grants, limits: limits, now: now)
        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: trust)
        runtime.activateSources()
        return runtime
    }

    func testColdAndWarmRegistrationCost() {
        let backend = Backend()
        let start = DispatchTime.now().uptimeNanoseconds
        let first = TelegramReadLibrary.make(backend: backend)
        let coldMicroseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
        XCTAssertEqual(first.unimplemented, [])
        XCTAssertTrue(backend.requests.isEmpty)

        let count = 1_000
        let warm = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<count {
            _ = TelegramReadLibrary.make(backend: backend)
        }
        let microsecondsPerRegistration = Double(DispatchTime.now().uptimeNanoseconds - warm) / Double(count * 1000)
        print("Telegram read registration (\(TelegramReadSource.allCases.count) sources): cold \(coldMicroseconds) μs, warm mean \(microsecondsPerRegistration) μs")
    }

    func testNonTelegramDocumentHasZeroTelegramOverhead() throws {
        let plainSource = """
        state count = 0
        VStack {
            Text("\\(count)").id("count")
            Button("Inc") { count = count + 1 }.id("inc")
        }
        """
        let doc = try LoomCompiler.compile(plainSource, libraries: nil, trust: .user)
        let rt = LoomRuntime(document: doc, libraries: nil, trust: .user)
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
        XCTAssertEqual(TelegramReadLibrary.liveSources.count, live.count)
        XCTAssertEqual(TelegramReadLibrary.asyncEligibleSources.count, progressive.count + once.count + sync.count)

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
            XCTAssertEqual(source.preferredInvocationKind, .source)
        }

        for source in [TelegramReadSource.chatsOnlineCount, .chatsSearchForumTopics] {
            XCTAssertEqual(source.delivery, .once, "\(source.rawValue) is a one-shot RPC")
            XCTAssertFalse(source.isLive)
            XCTAssertTrue(source.once)
            XCTAssertTrue(source.supportsAsync)
            XCTAssertEqual(source.preferredInvocationKind, .async)
        }

        for source in [TelegramReadSource.messagesLoad, .stickersSearch, .stickersSearchEmoji,
                       .profileResolveUsername, .themesWallpapers] {
            XCTAssertEqual(source.delivery, .progressive, "\(source.rawValue) is progressive")
            XCTAssertFalse(source.isLive)
            XCTAssertFalse(source.once)
            XCTAssertTrue(source.supportsAsync)
            XCTAssertEqual(source.preferredInvocationKind, .async)
        }
    }

    func testGalleryStreamsSelectedChatAndUnreadSummary() throws {
        let backend = Backend()
        let chat: Value = ["id": "peer:2:42", "peerId": "peer:2:42", "peer": ["title": "Design"], "title": "Design", "unreadCount": 2, "isUnread": true]
        let unreadSummary: Value = ["unreadMessages": 14, "unreadChats": 3, "totalUnreadMessages": 28, "totalUnreadChats": 6]
        backend.initial = [
            .chatsUnreadSummary: unreadSummary,
            .chatsList: ["items": [chat], "hasEarlier": false, "hasLater": false, "isLoading": false, "nextCursor": .null],
        ]
        let libraries = LoomTelegramLibraries.registry().merged(with: TelegramReadLibrary.make(backend: backend))
        let doc = try LoomCompiler.compile(try XCTUnwrap(TelegramReadLibrary.gallerySource), libraries: libraries, trust: .app)
        let view = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        view.activateSources()
        XCTAssertTrue(backend.requests.map(\.source).contains(.chatsList))
        XCTAssertTrue(backend.requests.map(\.source).contains(.chatsUnreadSummary))
        XCTAssertEqual(view.value(of: "unreadSummary"), unreadSummary)

        view.set("selected", "peer:2:42")
        _ = view.flush()
        let lastMsgReq = try XCTUnwrap(backend.requests.last { $0.source == .chatsLastMessages })
        XCTAssertEqual(lastMsgReq.arguments.peerId(0)?.id, 42)
        XCTAssertEqual(lastMsgReq.arguments.integer(1), 20)
        let msg1 = TelegramReadRecords.message(id: "message:2:42:0:7", peerId: "peer:2:42", text: "Ready for review", timestamp: 1795310000, isIncoming: true)
        lastMsgReq.emit([msg1])
        XCTAssertEqual(view.value(of: "messages"), [msg1])
        XCTAssertTrue(backend.requests.map(\.source).contains(.chatsPeerUnread))
        XCTAssertTrue(backend.requests.map(\.source).contains(.messagesTop))
        view.stopSources()
    }

    func testLiveChatUpdatesPushNewEditDeleteReactionAndReadState() throws {
        let backend = Backend()
        let view = try runtime("""
        import telegram
        state messages = [] from telegram.chats.lastMessages("peer:2:42", 20)
        VStack {
            for message in messages ?? [] key message.id {
                Text(message.text).id(message.id)
            }
        }
        """, backend: backend)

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
        let view = try runtime("""
        import telegram
        state messages = [] from telegram.chats.lastMessages("peer:2:42", 20)
        Text("")
        """, backend: backend, limits: limits, now: { clock })

        let req = try XCTUnwrap(backend.requests.first)
        req.emit([["id": "m1", "text": "v1"]])
        req.emit([["id": "m1", "text": "v2"]])
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v2"]])

        for i in 3...20 {
            req.emit([["id": "m1", "text": .string("v\(i)")]])
        }
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v2"]])

        clock += 0.02
        let settled = expectation(description: "coalesced final snapshot delivered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            settled.fulfill()
        }
        wait(for: [settled], timeout: 1.0)
        XCTAssertEqual(view.value(of: "messages"), [["id": "m1", "text": "v20"]])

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

        struct CaseSpec {
            let source: TelegramReadSource
            let call: String
            let payload: Value
            let verifyArgs: (TelegramReadArguments) -> Void
        }

        let cases: [CaseSpec] = [
            CaseSpec(source: .messagesInRange, call: #"telegram.messages.inRange("peer:2:42", 1795305600, 1795391999, 25, "\#(msgCursor)")"#,
                     payload: ["items": [], "from": 1795305600, "to": 1795391999, "hasEarlier": false, "hasLater": false, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42); XCTAssertEqual($0.int32(1), 1795305600); XCTAssertEqual($0.int32(2), 1795391999); XCTAssertEqual($0.integer(3), 25); XCTAssertEqual($0.messageCursor(4)?.string, msgCursor) }),
            CaseSpec(source: .messagesForDay, call: #"telegram.messages.forDay("peer:2:42", "2026-11-23", 14400, 20)"#,
                     payload: ["date": "2026-11-23", "items": []],
                     verifyArgs: { XCTAssertEqual($0.dayDate(1)?.string, "2026-11-23"); XCTAssertEqual($0.int32(2), 14400); XCTAssertEqual($0.integer(3), 20) }),
            CaseSpec(source: .messagesAround, call: #"telegram.messages.around("peer:2:42", "message:2:42:0:7", 30)"#,
                     payload: ["anchorId": "message:2:42:0:7", "items": [], "hasEarlier": true, "hasLater": true],
                     verifyArgs: { XCTAssertEqual($0.messageId(1)?.id, 7); XCTAssertEqual($0.integer(2), 30) }),
            CaseSpec(source: .messagesPinned, call: #"telegram.messages.pinned("peer:2:42", 10)"#,
                     payload: TelegramReadRecords.page(items: [], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42); XCTAssertEqual($0.integer(1), 10) }),
            CaseSpec(source: .messagesThread, call: #"telegram.messages.thread("peer:2:42", "99", 20)"#,
                     payload: TelegramReadRecords.page(items: [], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.int64(1), 99); XCTAssertEqual($0.integer(2), 20) }),
            CaseSpec(source: .messagesThreadInfo, call: #"telegram.messages.threadInfo("peer:2:42", "99")"#,
                     payload: ["title": "General", "unreadCount": 3],
                     verifyArgs: { XCTAssertEqual($0.int64(1), 99) }),
            CaseSpec(source: .messagesMedia, call: #"telegram.messages.media("peer:2:42", "photos", 40)"#,
                     payload: ["filter": "photos", "items": [], "hasEarlier": false, "hasLater": false, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.string(1), "photos"); XCTAssertEqual($0.integer(2), 40) }),
            CaseSpec(source: .messagesMediaCounts, call: #"telegram.messages.mediaCounts("peer:2:42")"#,
                     payload: ["photos": 12, "files": 4, "links": 9],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .messagesUnseenCounters, call: #"telegram.messages.unseenCounters("peer:2:42")"#,
                     payload: TelegramReadRecords.unseenCounters(unreadMentions: 2, unreadReactions: 5, unreadPollVotes: 1),
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .messagesUnseenMentions, call: #"telegram.messages.unseenMentions("peer:2:42", 15)"#,
                     payload: TelegramReadRecords.page(items: [], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.integer(1), 15) }),
            CaseSpec(source: .messagesUnseenReactions, call: #"telegram.messages.unseenReactions("peer:2:42", 15)"#,
                     payload: TelegramReadRecords.page(items: [], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.integer(1), 15) }),
            CaseSpec(source: .messagesTop, call: #"telegram.messages.top("peer:2:42")"#,
                     payload: ["id": "message:2:42:0:99", "text": "Latest"],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .messagesGroup, call: #"telegram.messages.group("message:2:42:0:7")"#,
                     payload: [["id": "message:2:42:0:7"], ["id": "message:2:42:0:8"]],
                     verifyArgs: { XCTAssertEqual($0.messageId(0)?.id, 7) }),
            CaseSpec(source: .messagesByLink, call: #"telegram.messages.byLink("https://t.me/telegram/123")"#,
                     payload: ["peer": ["id": "peer:2:1"], "message": ["id": "message:2:1:0:123"], "threadId": .null],
                     verifyArgs: { XCTAssertEqual($0.messageLink(0)?.messageId, 123) }),
            CaseSpec(source: .messagesActiveLiveLocations, call: #"telegram.messages.activeLiveLocations()"#,
                     payload: [],
                     verifyArgs: { _ in }),
            CaseSpec(source: .messagesPeerLiveLocations, call: #"telegram.messages.peerLiveLocations("peer:2:42")"#,
                     payload: ["peer": .null, "messages": []],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .messagesTranslationAvailability, call: #"telegram.messages.translationAvailability("peer:2:42")"#,
                     payload: TelegramReadRecords.translationAvailability(manualEnabled: true, autoEnabled: true, summaryEnabled: true, peerAutoTranslate: .bool(true), peerTranslationHidden: .bool(false)),
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .messagesSummary, call: #"telegram.messages.summary("message:2:42:0:7")"#,
                     payload: TelegramReadRecords.messageSummary(messageId: "message:2:42:0:7", hasSummary: true, summaryText: "Short summary", summaryFromLang: "en", hasTranslation: false, translationText: nil, translationToLang: nil),
                     verifyArgs: { XCTAssertEqual($0.messageId(0)?.id, 7) }),
            CaseSpec(source: .searchMessages, call: #"telegram.search.messages("release", "files", "peer:2:42", 25, "s:1", "peer:0:9", 1700000000, 1800000000, "groups", 2)"#,
                     payload: ["messages": [], "totalCount": 0, "isComplete": true, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.string(0), "release"); XCTAssertEqual($0.string(1), "files"); XCTAssertEqual($0.peerId(2)?.id, 42); XCTAssertEqual($0.int32(3), 25); XCTAssertEqual($0.string(4), "s:1"); XCTAssertEqual($0.peerId(5)?.id, 9); XCTAssertEqual($0.int32(6), 1700000000); XCTAssertEqual($0.int32(7), 1800000000); XCTAssertEqual($0.string(8), "groups"); XCTAssertEqual($0.int32(9), 2) }),
            CaseSpec(source: .searchHashtag, call: ##"telegram.search.hashtag("#swift", "peer:2:42", 20, "s:2")"##,
                     payload: ["messages": [], "totalCount": 0, "isComplete": true, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.string(0), "#swift"); XCTAssertEqual($0.peerId(1)?.id, 42); XCTAssertEqual($0.int32(2), 20); XCTAssertEqual($0.string(3), "s:2") }),
            CaseSpec(source: .searchCount, call: #"telegram.search.count("hello", "links", "peer:2:42")"#,
                     payload: 14,
                     verifyArgs: { XCTAssertEqual($0.string(0), "hello"); XCTAssertEqual($0.string(1), "links"); XCTAssertEqual($0.peerId(2)?.id, 42) }),
            CaseSpec(source: .searchChats, call: #"telegram.search.chats("design", "channels")"#,
                     payload: [["id": "peer:2:42", "title": "Design"]],
                     verifyArgs: { XCTAssertEqual($0.string(0), "design"); XCTAssertEqual($0.string(1), "channels") }),
            CaseSpec(source: .searchGifs, call: #"telegram.search.gifs("cat", "next-1")"#,
                     payload: ["items": [], "nextCursor": "next-2"],
                     verifyArgs: { XCTAssertEqual($0.string(0), "cat"); XCTAssertEqual($0.string(1), "next-1") }),
            CaseSpec(source: .chatsFiltered, call: #"telegram.chats.filtered("unread", nil, 25, "\#(chatCursor)")"#,
                     payload: ["items": [], "hasEarlier": false, "hasLater": false, "isLoading": false, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.string(0), "unread"); XCTAssertNil($0.int32(1)); XCTAssertEqual($0.integer(2), 25); XCTAssertEqual($0.chatCursor(3)?.string, chatCursor) }),
            CaseSpec(source: .chatsFolderChats, call: #"telegram.chats.folderChats(3, 20)"#,
                     payload: ["items": [], "hasEarlier": false, "hasLater": false, "isLoading": false, "nextCursor": .null],
                     verifyArgs: { XCTAssertEqual($0.int32(0), 3); XCTAssertEqual($0.integer(1), 20) }),
            CaseSpec(source: .chatsUnreadSummary, call: #"telegram.chats.unreadSummary()"#,
                     payload: ["unreadMessages": 12, "unreadChats": 4, "totalUnreadMessages": 30, "totalUnreadChats": 9],
                     verifyArgs: { _ in }),
            CaseSpec(source: .chatsPeerUnread, call: #"telegram.chats.peerUnread("peer:2:42")"#,
                     payload: ["peerId": "peer:2:42", "unreadCount": 4, "isUnread": true],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .chatsThreads, call: #"telegram.chats.threads("peer:2:42", false)"#,
                     payload: ["items": [], "isLoading": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42); XCTAssertEqual($0.bool(1), false) }),
            CaseSpec(source: .chatsPinnedIds, call: #"telegram.chats.pinnedIds("root")"#,
                     payload: ["peer:2:42"],
                     verifyArgs: { XCTAssertEqual($0.string(0), "root") }),
            CaseSpec(source: .chatsCommunitiesState, call: #"telegram.chats.communitiesState()"#,
                     payload: ["communityIds": []],
                     verifyArgs: { _ in }),
            CaseSpec(source: .chatsMembers, call: #"telegram.chats.members("peer:2:42", "admins", "ali", 10, 25)"#,
                     payload: ["items": [TelegramReadRecords.member(peer: ["id": "peer:0:9"], role: "admin", rank: "Lead", joinedAt: 1700000000)], "hasMore": false, "nextOffset": .null],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42); XCTAssertEqual($0.string(1), "admins"); XCTAssertEqual($0.string(2), "ali"); XCTAssertEqual($0.int32(3), 10); XCTAssertEqual($0.int32(4), 25) }),
            CaseSpec(source: .profileInfo, call: #"telegram.profile.info("peer:2:42")"#,
                     payload: ["peer": ["id": "peer:2:42"], "bio": "Design channel", "canViewStats": true],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .profilePresence, call: #"telegram.profile.presence("peer:0:9")"#,
                     payload: TelegramReadRecords.presence(status: "online", isOnline: true, lastSeenAt: 1795310300),
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .profileCommonChats, call: #"telegram.profile.commonChats("peer:0:9", 30)"#,
                     payload: ["peers": [], "count": 2, "isLoading": false, "canLoadMore": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9); XCTAssertEqual($0.integer(1), 30) }),
            CaseSpec(source: .contactsWithPresence, call: #"telegram.contacts.withPresence()"#,
                     payload: [["peer": ["id": "peer:0:9"], "presence": TelegramReadRecords.presence(status: "online", isOnline: true)]],
                     verifyArgs: { _ in }),
            CaseSpec(source: .stickersSaved, call: #"telegram.stickers.saved()"#,
                     payload: [],
                     verifyArgs: { _ in }),
            CaseSpec(source: .stickersRecent, call: #"telegram.stickers.recent()"#,
                     payload: [],
                     verifyArgs: { _ in }),
            CaseSpec(source: .stickersSavedGifs, call: #"telegram.stickers.savedGifs()"#,
                     payload: [],
                     verifyArgs: { _ in }),
            CaseSpec(source: .stickersFeaturedPacks, call: #"telegram.stickers.featuredPacks()"#,
                     payload: [],
                     verifyArgs: { _ in }),
            CaseSpec(source: .stickersEmojiCategories, call: #"telegram.stickers.emojiCategories("status")"#,
                     payload: ["groups": []],
                     verifyArgs: { XCTAssertEqual($0.string(0), "status") }),
            CaseSpec(source: .storiesPeerActive, call: #"telegram.stories.peerActive("peer:0:9")"#,
                     payload: ["peerId": "peer:0:9", "maxReadId": 5, "items": []],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .storiesPeerPinned, call: #"telegram.stories.peerPinned("peer:0:9")"#,
                     payload: ["items": [], "totalCount": 0, "isLoading": false, "hasMore": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .storiesPeerArchive, call: #"telegram.stories.peerArchive("peer:0:9")"#,
                     payload: ["items": [], "totalCount": 0, "isLoading": false, "hasMore": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .storiesPeerStats, call: #"telegram.stories.peerStats("peer:0:9")"#,
                     payload: ["totalCount": 3, "unseenCount": 1, "hasUnseenCloseFriends": false, "hasLiveItems": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .starsBalance, call: #"telegram.stars.balance()"#,
                     payload: TelegramReadRecords.starsBalance(amount: "1250", nanos: 0, isPending: false, isLoading: false),
                     verifyArgs: { _ in }),
            CaseSpec(source: .giftsPeer, call: #"telegram.gifts.peer("peer:0:9", "unique", "value", 20)"#,
                     payload: ["items": [], "count": 4, "isLoading": false, "hasMore": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9); XCTAssertEqual($0.string(1), "unique"); XCTAssertEqual($0.string(2), "value"); XCTAssertEqual($0.int32(3), 20) }),
            CaseSpec(source: .giftsPeerCount, call: #"telegram.gifts.peerCount("peer:0:9")"#,
                     payload: 4,
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 9) }),
            CaseSpec(source: .callsHistory, call: #"telegram.calls.history("missed", 20, "\#(msgCursor)")"#,
                     payload: TelegramReadRecords.page(items: [TelegramReadRecords.callItem(id: "message:0:9:0:4", peerId: "peer:0:9", peer: ["id": "peer:0:9"], timestamp: 1795300000, isIncoming: true, isVideo: false, duration: nil, discardReason: "missed", count: 1, messageIds: ["message:0:9:0:4"])], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.string(0), "missed"); XCTAssertEqual($0.integer(1), 20); XCTAssertEqual($0.messageCursor(2)?.string, msgCursor) }),
            CaseSpec(source: .savedMessagesTags, call: #"telegram.savedMessages.tags()"#,
                     payload: [TelegramReadRecords.savedTag(reaction: TelegramReadRecords.reaction(kind: "emoji", value: "⭐"), title: "Important", count: 8)],
                     verifyArgs: { _ in }),
            CaseSpec(source: .savedMessagesTagCounts, call: #"telegram.savedMessages.tagCounts()"#,
                     payload: [["reaction": TelegramReadRecords.reaction(kind: "emoji", value: "⭐"), "count": 8]],
                     verifyArgs: { _ in }),
            CaseSpec(source: .savedMessagesMessages, call: #"telegram.savedMessages.messages("custom:9001", 20)"#,
                     payload: TelegramReadRecords.page(items: [], hasEarlier: false),
                     verifyArgs: { XCTAssertEqual($0.string(0), "custom:9001"); XCTAssertEqual($0.integer(1), 20) }),
            CaseSpec(source: .statsCanView, call: #"telegram.stats.canView("peer:2:42")"#,
                     payload: ["peerId": "peer:2:42", "canViewStats": true, "isChannel": true, "isGroup": false, "isAdmin": true, "isCreator": false],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .statsChannel, call: #"telegram.stats.channel("peer:2:42")"#,
                     payload: ["periodStart": 1794000000, "periodEnd": 1795000000, "followers": ["current": 5000.0, "previous": 4800.0]],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 42) }),
            CaseSpec(source: .statsGroup, call: #"telegram.stats.group("peer:2:43")"#,
                     payload: ["periodStart": 1794000000, "periodEnd": 1795000000, "members": ["current": 300.0, "previous": 290.0]],
                     verifyArgs: { XCTAssertEqual($0.peerId(0)?.id, 43) }),
            CaseSpec(source: .statsMessage, call: #"telegram.stats.message("message:2:42:0:7")"#,
                     payload: ["views": 1200, "forwards": 45, "reactions": 88, "interactionsGraphDelta": "3600"],
                     verifyArgs: { XCTAssertEqual($0.messageId(0)?.id, 7) }),
        ]

        XCTAssertEqual(cases.count, 55)
        for spec in cases {
            let backend = Backend()
            backend.initial = [spec.source: spec.payload]
            let view = try runtime("""
            import telegram
            state out = nil from \(spec.call)
            Text("")
            """, backend: backend)
            let req = try XCTUnwrap(backend.requests.first, "Missing request for \(spec.source.rawValue)")
            XCTAssertEqual(req.source, spec.source)
            spec.verifyArgs(req.arguments)
            let expected = spec.source.isPaged ? TelegramReadPaging.normalized(spec.payload) : spec.payload
            XCTAssertEqual(view.value(of: "out"), expected, "Payload mismatch for \(spec.source.rawValue)")
            view.stopSources()
        }
    }

    func testNewPermissionCategoriesAreGatedIndependently() throws {
        let source = """
        import telegram
        state stars = nil from telegram.stars.balance()
        state stats = nil from telegram.stats.canView("peer:2:42")
        state gifts = nil from telegram.gifts.peer("peer:0:9")
        state calls = nil from telegram.calls.history()
        Text("")
        """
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

    func testAsyncFetchOnceDeliveryCancellationAndPermissions() async throws {
        let backend = Backend()
        backend.initial = [.messagesGet: ["id": "message:2:42:0:7", "text": "Fetched once"]]
        let value = await TelegramReadLibrary.fetchOnce(.messagesGet, values: ["message:2:42:0:7"], backend: backend)
        XCTAssertEqual(value, ["id": "message:2:42:0:7", "text": "Fetched once"])
        XCTAssertEqual(backend.disposed, [.messagesGet])

        let deniedBackend = Backend()
        let denied = await TelegramReadLibrary.fetchOnce(.starsBalance, backend: deniedBackend, trust: .user, grants: [])
        XCTAssertEqual(denied, .null)
        XCTAssertTrue(deniedBackend.requests.isEmpty)

        let progressiveBackend = Backend()
        progressiveBackend.onStart = { _, _, emit, complete in
            emit(["status": "loading", "messages": []])
            emit(["status": "ready", "messages": [["id": "message:2:42:0:7"]]])
            complete()
        }
        let finalProgressive = await TelegramReadLibrary.fetchOnce(.messagesLoad, values: [["message:2:42:0:7"]], backend: progressiveBackend)
        XCTAssertEqual(finalProgressive, ["status": "ready", "messages": [["id": "message:2:42:0:7"]]])

        let liveBackend = Backend()
        liveBackend.onStart = { _, _, emit, _ in
            emit(["amount": "42", "nanos": 0, "isPending": false, "isLoading": false])
            emit(["amount": "99", "nanos": 0, "isPending": false, "isLoading": false])
        }
        let snapshot = await TelegramReadLibrary.fetchOnce(.starsBalance, backend: liveBackend)
        XCTAssertEqual(snapshot, ["amount": "42", "nanos": 0, "isPending": false, "isLoading": false])
        XCTAssertEqual(liveBackend.disposed, [.starsBalance])

        let cancelBackend = Backend()
        var resolved: Value?
        let cancel = TelegramReadLibrary.fetchOnce(.messagesGet, values: ["message:2:42:0:7"], backend: cancelBackend) {
            resolved = $0
        }
        XCTAssertNil(resolved)
        cancel()
        XCTAssertEqual(resolved, .null)
        XCTAssertEqual(cancelBackend.disposed, [.messagesGet])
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
        let view = try runtime("""
        import telegram
        state a = [] from telegram.messages.forDay("peer:2:42", "2025-02-29")
        state b = [] from telegram.messages.forDay("peer:2:42", "2026-11-23", 99999)
        state c = [] from telegram.search.messages("hi", "invalidFilter")
        state d = [] from telegram.chats.filtered("invalidChatFilter")
        state e = [] from telegram.chats.members("peer:2:42", "invalidRole")
        state f = [] from telegram.messages.byLink("https://example.com/a/1")
        state g = [] from telegram.savedMessages.messages("custom:notanint")
        state h = [] from telegram.calls.history("invalidScope")
        Text("")
        """, backend: backend)
        XCTAssertTrue(backend.requests.isEmpty)
        for slot in ["a", "b", "c", "d", "e", "f", "g", "h"] {
            XCTAssertEqual(view.value(of: slot), Value.null)
        }
    }

    func testLargeView10kMessagesLiveUpdatePerf() throws {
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
        var base: [Value] = []
        base.reserveCapacity(total)
        for i in 0..<total {
            base.append(TelegramReadRecords.message(
                id: .string("message:2:42:0:\(i + 1)"),
                peerId: "peer:2:42",
                text: "Message #\(i + 1)",
                timestamp: 1_795_000_000 + i,
                isIncoming: (i & 1) == 0,
                isRead: true
            ))
        }

        var withAppend = base
        withAppend.insert(TelegramReadRecords.message(
            id: "message:2:42:0:10001", peerId: "peer:2:42", text: "Live arrival",
            timestamp: 1_795_020_000, isIncoming: true, isRead: false
        ), at: 0)

        var withEdit = withAppend
        withEdit[0] = TelegramReadRecords.message(
            id: "message:2:42:0:10001", peerId: "peer:2:42", text: "Live arrival (edited)",
            timestamp: 1_795_020_000, isIncoming: true, isRead: true, isEdited: true, editedAt: 1_795_020_010,
            reactions: [TelegramReadRecords.reactionCount(reaction: TelegramReadRecords.reaction(kind: "emoji", value: "👍"), count: 1, isSelected: true)]
        )

        var withDelete = withEdit
        withDelete.remove(at: 500)

        let syncBackend = Backend()
        let syncView = try runtime(docSource, backend: syncBackend)
        XCTAssertFalse(syncView.keyedListSlots.isEmpty)
        _ = syncView.flush()
        let syncReq = try XCTUnwrap(syncBackend.requests.first)

        func measureSync(_ next: [Value], expectedCount: Int) -> Double {
            let t0 = DispatchTime.now().uptimeNanoseconds
            syncReq.emit(.list(next))
            _ = syncView.flush()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
            if case let .list(current) = syncView.value(of: "messages") {
                XCTAssertEqual(current.count, expectedCount)
            } else {
                XCTFail("Expected message list")
            }
            return ms
        }

        let syncInit = measureSync(base, expectedCount: total)
        let syncAppend = measureSync(withAppend, expectedCount: total + 1)
        let syncEdit = measureSync(withEdit, expectedCount: total + 1)
        let syncDelete = measureSync(withDelete, expectedCount: total)
        syncView.stopSources()

        let previousOffMain = LoomListOps.offMain
        LoomListOps.offMain = true
        defer { LoomListOps.offMain = previousOffMain }

        let offBackend = Backend()
        let offView = try runtime(docSource, backend: offBackend)
        _ = offView.flush()
        let offReq = try XCTUnwrap(offBackend.requests.first)

        func measureOffMain(_ label: String, next: [Value], expectedCount: Int) -> (offMainMs: Double, totalMs: Double, mainFlushMs: Double) {
            var offMainMs = 0.0
            var totalMs = 0.0
            var mainFlushMs = 0.0
            let done = expectation(description: label)
            DispatchQueue.global(qos: .userInitiated).async {
                let t0 = DispatchTime.now().uptimeNanoseconds
                offReq.emit(.list(next))
                let t1 = DispatchTime.now().uptimeNanoseconds
                offMainMs = Double(t1 - t0) / 1_000_000.0
                DispatchQueue.main.async {
                    let m0 = DispatchTime.now().uptimeNanoseconds
                    _ = offView.flush()
                    let m1 = DispatchTime.now().uptimeNanoseconds
                    mainFlushMs = Double(m1 - m0) / 1_000_000.0
                    totalMs = Double(m1 - t0) / 1_000_000.0
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 10.0)
            if case let .list(current) = offView.value(of: "messages") {
                XCTAssertEqual(current.count, expectedCount)
            } else {
                XCTFail("Expected list for \(label)")
            }
            return (offMainMs, totalMs, mainFlushMs)
        }

        let offInit = measureOffMain("off-init", next: base, expectedCount: total)
        let offAppend = measureOffMain("off-append", next: withAppend, expectedCount: total + 1)
        let offEdit = measureOffMain("off-edit", next: withEdit, expectedCount: total + 1)
        let offDelete = measureOffMain("off-delete", next: withDelete, expectedCount: total)
        offView.stopSources()

        print(String(
            format: "10k live view sync-main: init=%.2f ms | append=%.2f ms | edit=%.2f ms | delete=%.2f ms",
            syncInit, syncAppend, syncEdit, syncDelete
        ))
        print(String(
            format: "10k live view off-main: init(off=%.2f, flush=%.2f) ms | append(off=%.2f, flush=%.2f) ms | edit(off=%.2f, flush=%.2f) ms | delete(off=%.2f, flush=%.2f) ms",
            offInit.offMainMs, offInit.mainFlushMs,
            offAppend.offMainMs, offAppend.mainFlushMs,
            offEdit.offMainMs, offEdit.mainFlushMs,
            offDelete.offMainMs, offDelete.mainFlushMs
        ))
    }

    func testTrustAndCategoryAreBothRequiredAtRuntime() throws {
        let source = """
        import telegram
        state chats = [] from telegram.chats.list()
        state contacts = [] from telegram.contacts.list()
        Text("")
        """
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
        let view = try runtime("""
        import telegram
        state message = nil from telegram.messages.get("message:2:42:0:7")
        Text("")
        """, backend: backend)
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
        let view = try runtime("""
        import telegram
        state message = nil from telegram.messages.get("message:2:42:0:7")
        Text("")
        """, backend: backend)
        XCTAssertEqual(view.value(of: "message"), ["status": "suspended", "reason": "Hidden Chats is unlocked"])
        XCTAssertTrue(backend.disposed.isEmpty)
        backend.requests.first?.emit("ready")
        XCTAssertEqual(view.value(of: "message"), "ready")
        XCTAssertEqual(backend.disposed, [.messagesGet])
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
        let view = try runtime("""
        import telegram
        state chats = nil from telegram.chats.list()
        Text("")
        """, backend: backend, limits: limits)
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

    func testFetchOnceWaitsWhilePrivateSpaceIsUnlocked() throws {
        let backend = Backend()
        var results: [Value] = []
        let cancel = TelegramReadLibrary.fetchOnce(.messagesGet, values: ["message:2:42:0:7"], backend: backend) {
            results.append($0)
        }
        defer { cancel() }
        let request = try XCTUnwrap(backend.requests.first)
        request.emit(TelegramReadVisibility.suspended)
        XCTAssertTrue(results.isEmpty)
        request.emit("visible")
        XCTAssertEqual(results, ["visible"])
        XCTAssertEqual(backend.disposed, [.messagesGet])
    }

    func testEmptyOneShotClearsPreviousResultAndReleasesBudget() throws {
        let backend = Backend()
        let view = try runtime("""
        import telegram
        state selected = "message:2:42:0:7"
        state message = "placeholder" from telegram.messages.get(selected)
        Text("")
        """, backend: backend, limits: .init(concurrent: 1))
        backend.requests.first?.complete()
        XCTAssertEqual(view.value(of: "message"), Value.null)
        view.set("selected", "message:2:42:0:8")
        _ = view.flush()
        XCTAssertEqual(backend.requests.count, 2)
    }

    func testStreamDisposesOnRestartAndRuntimeDeinit() throws {
        let backend = Backend()
        var view: LoomRuntime? = try runtime("""
        import telegram
        state selected = "peer:2:42"
        state messages = [] from telegram.chats.lastMessages(selected)
        Text("")
        """, backend: backend)
        weak var weakRuntime: LoomRuntime?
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

    func testQueuedPublishIsDiscardedAfterSourceStops() throws {
        let backend = Backend()
        let view = try runtime("""
        import telegram
        state contacts = [] from telegram.contacts.list()
        Text("")
        """, backend: backend)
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

    func testSourceBudgetRefillsAndIsPerLibrarySession() throws {
        let source = """
        import telegram
        state selected = "root"
        state chats = [] from telegram.chats.list(selected)
        state contacts = [] from telegram.contacts.list()
        Text("")
        """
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
        let view = try runtime("""
        import telegram
        state a = [] from telegram.chats.lastMessages("peer:3:42")
        state b = [] from telegram.chats.list("root", 201)
        state c = [] from telegram.chats.list("root", "20")
        state d = [] from telegram.messages.load([])
        state e = [] from telegram.messages.get("message:2:42:2:1")
        state f = [] from telegram.stickers.loadPack("../token", true)
        Text("")
        """, backend: backend)
        XCTAssertTrue(backend.requests.isEmpty)
        for slot in ["a", "b", "c", "d", "e", "f"] {
            XCTAssertEqual(view.value(of: slot), Value.null)
        }
    }

    func testOpaqueIdsRoundTripExactly() {
        let ids = ["peer:0:9007199254740993", "peer:2:72057594037927935"]
        XCTAssertEqual(ids.compactMap { TelegramReadPeerID($0)?.string }, ids)
        XCTAssertEqual(TelegramReadMessageID("message:2:42:0:2147483647")?.string, "message:2:42:0:2147483647")
        XCTAssertEqual(TelegramReadMediaID("media:5:-9223372036854775808")?.string, "media:5:-9223372036854775808")
        for invalid in ["peer:3:4", "peer:0:0", "peer:0:+5", "peer:0:05", "peer:2:72057594037927936"] {
            XCTAssertNil(TelegramReadPeerID(invalid))
        }
    }

    func testRecordFixtures() {
        let peer = TelegramReadRecords.peer(id: "peer:2:42", kind: "group", title: "Design")
        let expectedPeer: Value = ["id": "peer:2:42", "kind": "group", "title": "Design", "username": .null, "avatars": []]
        XCTAssertEqual(peer, expectedPeer)
        let media = TelegramReadRecords.media(kind: "photo", id: "media:0:3", resourceId: "resource-3", image: "photo:42_0_7")
        XCTAssertEqual(media, ["kind": "photo", "id": "media:0:3", "resourceId": "resource-3", "image": "photo:42_0_7", "mimeType": .null, "representations": []])
        let reaction = TelegramReadRecords.reaction(kind: "custom", value: "7001")
        XCTAssertEqual(reaction, ["kind": "custom", "value": "7001"])
        let rc = TelegramReadRecords.reactionCount(reaction: reaction, count: 4, isSelected: true)
        let message = TelegramReadRecords.message(
            id: "message:2:42:0:7", peerId: "peer:2:42", author: peer, text: "Hello",
            timestamp: 123, isIncoming: true, media: [media], isRead: true, isEdited: true, editedAt: 130,
            isPinned: true, replyToMessageId: "message:2:42:0:6", threadId: "6", replyCount: 2,
            groupingKey: "55", views: 100, forwards: 5, reactions: [rc], hasTranslation: true, hasSummary: true
        )
        XCTAssertEqual(message, [
            "id": "message:2:42:0:7", "peerId": "peer:2:42", "author": peer, "text": "Hello",
            "timestamp": 123, "isIncoming": true, "isRead": true, "isEdited": true, "editedAt": 130,
            "isPinned": true, "replyToMessageId": "message:2:42:0:6", "threadId": "6", "replyCount": 2,
            "groupingKey": "55", "views": 100, "forwards": 5, "reactions": [rc],
            "hasTranslation": true, "hasSummary": true, "media": [media],
            "entities": [], "webPage": .null, "replyToAuthorId": .null,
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
        XCTAssertEqual(TelegramReadRecords.pack(id: "pack:0:6", title: "Birds", name: "Birds", count: 3),
                       ["id": "pack:0:6", "title": "Birds", "name": "Birds", "count": 3])
        XCTAssertEqual(TelegramReadRecords.gift(kind: "collectible", id: "9", title: "Rose", media: media, slug: "rose-1", number: 1),
                       ["kind": "collectible", "id": "9", "title": "Rose", "media": media, "slug": "rose-1", "number": 1,
                        "stars": .null, "convertStars": .null, "availabilityRemains": .null, "availabilityTotal": .null, "soldOut": false])
    }

    func testTelegramReadLibraryCompletionAndDocumentation() {
        let decl = TelegramReadLibrary.declaration
        XCTAssertEqual(
            decl.functions.count,
            TelegramReadSource.allCases.count + TelegramReadLibrary.asyncEligibleSources.count + TelegramWriteOperation.allCases.count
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
