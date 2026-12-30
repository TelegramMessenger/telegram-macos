import AppAnalytics
import AppWiring
import ChatUI
import InputDataUI
import LoomCore
import LoomTelegramAPI
import PlatformServices
@testable import StoriesUI
import SwiftSignalKit
import TelegramApi
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramHelpers
import TelegramMediaImages
import TelegramTheme
import XCTest

private final class OwnStories: StoryListContext {
    let state: Signal<StoryListContextState, NoError>
    var loads = 0

    init(_ owner: EnginePeer.Id) {
        let items = [Int32(1), 3].map { id in
            let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: Int64(id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return StoryListContextState.Item(id: EngineStoryId(peerId: owner, id: id), storyItem: EngineStoryItem(
                id: id, timestamp: 1_700_000_000, expirationTimestamp: .max, media: EngineMedia(photo), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil,
                isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: true, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: []), peer: nil)
        }
        state = .single(StoryListContextState(peerReference: .user(id: owner.id._internalGetInt64Value(), accessHash: 1), items: items, availableLanguages: [], availableFolders: [.init(id: 9, title: "Trips")],
                                              pinnedIds: [1], totalCount: 2, loadMoreToken: nil, isCached: false, hasCache: false, allEntityFiles: [:], isLoading: false))
    }

    func loadMore(completion: (() -> Void)?) { loads += 1 }
}

final class StoriesWiringTests: WiringTestCase {
    func testThePageOfStoriesShowsItsSelectionAndAlbumsAndLoadsMore() throws {
        let context = try account(), stories = OwnStories(context.peerId), call = LoomCall(trust: .app) { _, _ in }
        AppHooks.install { nil }
        let owner = TelegramUser(id: context.peerId, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([owner], update: { $1 }) }.start()
        let page = try XCTUnwrap(LoomScreens.controller("stories.media.grid", context: context, native: ["peerId": context.peerId, "list": stories]) as? LoomScreenController)
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 600, height: 600))
        page.onEvent?("attach", [])
        let session = try XCTUnwrap(page.hostObject("storyMedia") as StoryMediaSession?)
        var panel: LoomRecord = [:], items: [String] = []
        let stops = [session.observe(try XCTUnwrap(LoomReadRequest(.mediaPanel, [])), call: call) { if case let .record(value) = $0 { panel = value } },
                     session.observe(try XCTUnwrap(LoomReadRequest(.mediaGrid, [])), call: call) {
                         guard case let .record(value) = $0 else { return }
                         items = (value["items"]?.asList ?? []).compactMap { if case let .record(row) = $0 { row["id"]?.asString } else { nil } }
                     }]
        waitUntil("The stories are listed") { items.count == 2 && panel["access"] == true }
        XCTAssertEqual(["selecting", "selection", "pinnedIds", "itemCount", "archived", "selected"].map { panel[$0] }, [false, [], [1], 2, false, -1])
        XCTAssertEqual(panel["folders"], [["id": 9, "title": "Trips"]])
        for item in items { session.perform(["action": "toggleStory", "key": .string(item)], on: page) }
        waitUntil("Both stories are selected") { Set(panel["selection"]?.asList?.compactMap(\.asInt) ?? []) == [1, 3] }
        XCTAssertEqual(panel["selecting"], true)
        session.perform(["action": "selectAlbum", "id": 9], on: page)
        waitUntil("The album is picked") { panel["selected"] == 9 }
        session.perform(["action": "selectAlbum", "id": -1], on: page)
        session.perform(try XCTUnwrap(LoomActionRequest(.mediaLoadMore, [])), call: call)
        XCTAssertEqual(stories.loads, 1)
        stops.forEach { $0() }
    }

    private let toEveryone: Value = ["sendAs": "", "selected": "everyone", "audiences": ["everyone": [], "contacts": [], "friends": [], "selected": []], "screenshots": true, "pin": true]

    private func storyPost(_ server: PendingPageServer, _ story: EngineStoryItem? = nil, isShared: Bool = false) throws -> StoryPostMedia {
        let context = try account(server: server), people = (1...4).map { wiringUser(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)), "Ada", accessHash: .personal($0)) }
        _ = context.engine.messages.debugApplySampleUpdates {
            $0.updatePeersInternal(people, update: { $1 })
            $0.replaceContactPeerIds(Set(people.map(\.id)))
        }.start()
        let settings = story.map { StoryContentItem(position: nil, dayCounters: nil, peer: nil, storyItem: $0, itemPeer: nil) }.map { isShared ? StoryPrivacyReason.share($0) : .settings($0) }
        let post = StoryPostMedia(context: context, presentation: darkAppearance, reason: settings ?? .upload(.image(TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])), EnginePeer(people[0])))
        addTeardownBlock { post.close() }
        return post
    }

    func testAStoredCloseFriendIsOnTheListAndARefusedOneIsNot() throws {
        let server = PendingPageServer("editCloseFriends"), post = try storyPost(server)
        var friends: Value?, answers: [Bool] = []
        func call() -> LoomCall { LoomCall(trust: .app, token: LoomCallToken { answers.append((try? $0.get()) != nil) }) { _, _ in } }
        let stop = post.observe(try XCTUnwrap(LoomReadRequest(.postingAccount, [])), call: call()) { if case let .record(account) = $0 { friends = account["friends"] } }
        defer { stop() }
        waitUntil("Nobody is a close friend") { friends == [] }
        for isStored in [false, true] {
            post.write(try XCTUnwrap(LoomWriteRequest(.saveAudience, ["friends", ["1"]])), call: call())
            waitUntil("The server is asked") { server.requestCount == 1 }
            if isStored { try server.reply { $0.appendInt32(-1720552011) } } else { server.refuse("REFUSED") }
            waitUntil("The page hears it and has the list of the server") { answers.last == isStored && friends == (isStored ? [["id": "1", "name": "Ada"]] : []) }
        }
    }

    func testTheMenuOfAViewerFollowsContactsAndBlocks() throws {
        let server = PendingPageServer("getStoryViewsList", "contacts.block"), context = try account(server: server)
        let people = (1...5).map { wiringUser(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)), "Ada", accessHash: .personal($0)) }
        _ = context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal(people) { $1 }; $0.replaceContactPeerIds([people[0].id]) }.start()
        let story = makeVideoStoryItem(peerId: people[0].id, id: 7, duration: 1, timestamp: .max - 86_400).storyItem
        let list = context.engine.messages.storyViewList(peerId: people[0].id, id: 7, views: try XCTUnwrap(story.views), listMode: .everyone, sortMode: .reactionsFirst)
        let viewers = StoryViewerImages(context: context, list: list, peerId: people[0].id, isChannel: false, story: story, presentation: darkAppearance, analyticsContext: Analytics.shared.unresolvedContext())
        var menus: [String: Value] = [:], events: [[Value]] = []
        let call = LoomCall(trust: .app) { events.append([.string($0)] + $1) }
        let stop = viewers.observe(try XCTUnwrap(LoomReadRequest(.viewers, ["everyone", "reactions", ""])), call: call) { page in
            guard case let .record(page) = page, let rows = page["rows"]?.asList else { return }
            menus = rows.reduce(into: [:]) { if case let .record(row) = $1 { $0[row["peerId"]?.text ?? ""] = row["menu"] } }
        }
        func answer(_ result: Any) { server.pending.swap([]).first?.completed(.success(NetworkEngineResponse(result: BoxedMessage(result), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)))) }
        func blocking(_ id: Int64) -> Data { Api.functions.contacts.block(flags: 0, untilDate: nil, id: .inputPeerUser(.init(userId: id, accessHash: id))).1.makeData() }
        func menu(contact: Bool = false, blocked: Bool = false, hidden: Bool = false) -> Value { ["contact": .bool(contact), "blocked": .bool(blocked), "hidesStories": .bool(hidden)] }
        waitUntil("The viewers are asked for") { server.requestCount == 1 }
        let repost = Api.StoryItem.storyItem(.init(flags: 0, id: 7, date: 1, fromId: nil, fwdFrom: nil, expireDate: .max, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil))
        let views = [Int32(0), 1, 2, 0].enumerated().map { Api.StoryView.storyView(.init(flags: $1, userId: Int64($0 + 1), date: 1, reaction: nil)) } + [.storyViewPublicRepost(.init(flags: 0, peerId: .peerUser(.init(userId: 5)), story: repost))]
        answer(Api.stories.StoryViewsList.storyViewsList(.init(flags: 0, count: 5, viewsCount: 5, forwardsCount: 1, reactionsCount: 0, views: views, chats: [], users: [], nextOffset: nil)))
        let shown = ["1": menu(contact: true), "2": menu(blocked: true), "3": menu(hidden: true), "4": menu(), "5": .null]
        waitUntil("Each viewer has the menu that the account knows, or none") { menus == shown }
        for (peer, action) in [("1", "block"), ("2", "block"), ("3", "hide"), ("4", "unblock"), ("4", "delete"), ("5", "block")] {
            viewers.perform(try XCTUnwrap(LoomActionRequest(.updateViewer, [.string(peer), .string(action)])), call: call)
            settle()
        }
        XCTAssertEqual(server.requestCount, 0)
        viewers.perform(try XCTUnwrap(LoomActionRequest(.updateViewer, ["4", "block"])), call: call)
        waitUntil("Only an action that still fits is sent") { server.pending.with { $0.map(\.payload) == [blocking(4)] } }
        answer(Api.Bool.boolTrue)
        waitUntil("The page hears it") { events == [["viewerUpdated", "block", "Ada"]] && menus["4"] == menu(blocked: true) }
        _ = context.engine.messages.debugApplySampleUpdates { $0.replaceContactPeerIds([people[3].id]) }.start()
        waitUntil("The menus follow the contacts") { menus["1"] == menu() && menus["4"] == menu(contact: true, blocked: true) }
        stop()
        var items: [Value] = [], replies: [(Value) -> Void] = []
        AppData.install(libraries, backend: AppData.backend { nil })
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [window] _ in window }, account: { _ in nil }, menu: { [environment] _ in (environment.context, nil) }))
        libraries.implementAction("ui.menu") { args, _ in items = args[1].asList ?? [] }
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let modal = try XCTUnwrap(LoomScreens.modal("stories.viewers", context: context, native: ["viewers": viewers])), page = modal.screen
        page.libraries = page.libraries.map(libraries.merged) ?? libraries
        LoomScreens.present(modal, for: window)
        let view = try XCTUnwrap(page.loomView)
        func search(_ name: String, finds isFound: Bool) { page.set("query", .string(name)); waitUntil("The list has changed") { view.updateNow(); return (view.element(id: "view-3") != nil) == isFound } }
        for (id, button, changesEarly) in [(Int64(3), "cancel", false), (3, "ok", true), (1, "ok", false)] {
            search("", finds: true)
            let row = view.rect(of: try XCTUnwrap(view.element(id: "view-\(id)")))
            let press = DesktopInputEvent(typeMask: 0, kind: .rightMouseDown, hostWindow: window, clickCount: 1, location: view.convert(CGPoint(x: row.midX, y: row.midY), to: nil))
            view.rightMouseDown(with: try XCTUnwrap(press.loomEvent))
            if changesEarly { search("Bob", finds: false) }
            page.handle("viewerMenuPicked", [try XCTUnwrap(LoomRecordFields(items.last)["id"])])
            search("Bob", finds: false)
            waitUntil("The page asks before it acts") { replies.count == 1 && server.requestCount == 0 }
            try XCTUnwrap(replies.popLast())(LoomAsk.answer(button: button, checked: false))
            settle()
            viewers.perform(try XCTUnwrap(LoomActionRequest(.updateViewer, [.string(String(id)), "block"])), call: call)
            settle()
            XCTAssertEqual(server.pending.with { $0.map(\.payload) }, button == "ok" ? [blocking(id)] : [], "Only a yes, once, for the person who was chosen")
            answer(Api.Bool.boolTrue)
        }
    }

    func testStoriesStayHiddenFromWhomAnotherDeviceHid() throws {
        let server = PendingPageServer("etBlocked"), post = try storyPost(server)
        var replies = 0
        func write(_ operation: LoomAppDataWrite, _ values: [Value], _ hidden: [Int64]) throws {
            post.write(try XCTUnwrap(LoomWriteRequest(operation, values)), call: LoomCall(trust: .app, token: LoomCallToken { _ in replies += 1 }) { _, _ in })
            waitUntil("The page asks who is hidden") { server.pending.with { !$0.isEmpty } }
            let blocked = Api.contacts.Blocked.blocked(.init(blocked: hidden.map { .peerBlocked(.init(peerId: .peerUser(.init(userId: $0)), date: 0)) }, chats: [], users: []))
            for request in server.pending.swap([]) { request.completed(.success(NetworkEngineResponse(result: BoxedMessage(blocked), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)))) }
        }
        try write(.blockedAudience, [], [1, 2])
        waitUntil("The list is here") { replies == 1 }
        try write(.saveAudience, ["blocked", ["1", "4"]], [1, 2, 3])
        let expected = Api.functions.contacts.setBlocked(flags: 1, id: [Int64(1), 3, 4].map { .inputPeerUser(.init(userId: $0, accessHash: $0)) }, limit: 3).1.makeData()
        waitUntil("Only the own changes are laid over the new list") { server.pending.with { $0.contains { $0.payload == expected } } }
    }

    func testTheAudienceOfAStoryKeepsWhatAnotherDeviceChanged() throws {
        let server = PendingPageServer("getStoriesByID", "editStory")
        let post = try storyPost(server, makeVideoStoryItem(peerId: EnginePeer.Id(1), id: 7, duration: 1, timestamp: 1).storyItem)
        var answers: [[Value]] = []
        func press(_ selected: String, _ excluded: [Value], _ now: [Api.PrivacyRule]? = nil) throws {
            let audiences: Value = ["everyone": .list(excluded), "contacts": [], "friends": [], "selected": []]
            let submission: Value = ["sendAs": "", "selected": .string(selected), "audiences": audiences, "screenshots": true, "pin": true]
            post.perform(try XCTUnwrap(LoomActionRequest(.postStory, [submission, "", [], 24, []])), call: LoomCall(trust: .app, token: nil) { answers.append([.string($0)] + $1) })
            guard let now else { return }
            waitUntil("The story is asked for") { server.requestCount == 1 }
            let item = Api.StoryItem.storyItem(.init(flags: 0, id: 7, date: 1, fromId: nil, fwdFrom: nil, expireDate: .max, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: now, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil))
            let stories = Api.stories.Stories.stories(.init(flags: 0, count: 1, stories: [item], pinnedToTop: nil, chats: [], users: []))
            server.pending.swap([]).first?.completed(.success(NetworkEngineResponse(result: BoxedMessage(stories), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
        func sends(_ rules: [Api.InputPrivacyRule]) {
            let expected = Api.functions.stories.editStory(flags: 1 << 2, peer: .inputPeerSelf, id: 7, media: nil, mediaAreas: nil, caption: nil, entities: nil, privacyRules: rules, music: nil).1.makeData()
            waitUntil("The audience is sent") { server.pending.with { $0.map(\.payload) == [expected] } }
            server.refuse("STORY_NOT_MODIFIED")
            waitUntil("The page hears it") { answers.last == ["submitted", "ok"] }
        }
        func excluding(_ ids: Int64...) -> [Api.InputPrivacyRule] {
            [.inputPrivacyValueDisallowUsers(.init(users: ids.map { .inputUser(.init(userId: $0, accessHash: $0)) })), .inputPrivacyValueAllowAll]
        }
        try press("everyone", [])
        waitUntil("Nothing was changed here") { answers == [["submitted", "same"]] }
        XCTAssertEqual(server.requestCount, 0)
        try press("everyone", ["1"], [.privacyValueDisallowUsers(.init(users: [2])), .privacyValueAllowAll])
        sends(excluding(2, 1))
        try press("friends", ["1"], [.privacyValueAllowAll])
        sends([.inputPrivacyValueAllowCloseFriends])
        try press("everyone", ["1"], [.privacyValueAllowCloseFriends])
        waitUntil("The page shows the audience of the server") { answers.last == ["submitted", "changed", ["base": "friends", "peers": []]] }
        XCTAssertEqual(server.requestCount, 0)
        try press("friends", ["1"])
        waitUntil("The shown audience is left alone") { answers.last == ["submitted", "same"] }
        try press("contacts", ["1"], [.privacyValueAllowAll])
        waitUntil("Both chose another kind") { answers.last == ["submitted", "changed", ["base": "everyone", "peers": []]] }
        XCTAssertEqual(server.requestCount, 0)
        try press("everyone", ["1"], [.privacyValueAllowAll])
        sends(excluding(1))
        try press("everyone", ["1"])
        waitUntil("The story is asked for") { server.requestCount == 1 }
        server.refuse("PEER_ID_INVALID")
        waitUntil("The page hears that it failed") { answers.last == ["submitted", "failed"] }
        XCTAssertEqual(server.requestCount, 0)
    }

    func testASharedStoryNamesTheLimitThatStopsIt() throws {
        let server = PendingPageServer("canSendStory"), post = try storyPost(server, makeVideoStoryItem(peerId: EnginePeer.Id(1), id: 7, duration: 1, timestamp: 1).storyItem, isShared: true)
        for (reason, answer) in [("", "active"), ("STORIES_TOO_MUCH", "active"), ("STORY_SEND_FLOOD_WEEKLY_60", "weekly"), ("STORY_SEND_FLOOD_MONTHLY_60", "monthly"), ("PREMIUM_ACCOUNT_REQUIRED", "premium"), ("PEER_ID_INVALID", "error")] {
            var answers: [[Value]] = []
            post.perform(try XCTUnwrap(LoomActionRequest(.postStory, [toEveryone, "", [], 24, []])), call: LoomCall(trust: .app, token: nil) { answers.append([.string($0)] + $1) })
            waitUntil("The server is asked") { server.requestCount == 1 }
            if reason.isEmpty { try server.reply { $0.appendInt32(-1014513586); $0.appendInt32(0) } } else { server.refuse(reason) }
            waitUntil("The page hears it") { !answers.isEmpty }
            XCTAssertEqual(answers, [["submitted", .string(answer)]])
        }
    }

    func testOnlyAStoryThatTelegramRefusesIsReported() throws {
        let picture = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [.init(dimensions: .init(width: 9, height: 16), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: .cloud(imageId: 1, accessHash: 1, fileReference: Data([1])), partialReference: nil, flags: [])
        let server = PendingPageServer("canSendStory", "sendStory"), post = try storyPost(server, makeVideoStoryItem(peerId: EnginePeer.Id(1), id: 7, duration: 1, timestamp: 1, picture: picture).storyItem, isShared: true)
        let posted = Api.Updates.updateShort(.init(update: .updateStory(.init(peer: .peerUser(.init(userId: 1)), story: .storyItem(.init(flags: 0, id: 8, date: 1, fromId: nil, fwdFrom: nil, expireDate: .max, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil)))), date: 1))
        for isPosted in [true, false, false] {
            post.perform(try XCTUnwrap(LoomActionRequest(.postStory, [toEveryone, "", [], 24, []])), call: LoomCall(trust: .app) { _, _ in })
            waitUntil("The server is asked for a place") { server.requestCount == 1 }
            try server.reply { $0.appendInt32(-1014513586); $0.appendInt32(3) }
            waitUntil("The story is sent") { server.requestCount == 1 }
            if isPosted { try server.reply { posted.serialize($0, true) } } else { server.refuse("MEDIA_INVALID") }
        }
        waitUntil("Each refused story is reported") { toasts.count >= 2 }
        XCTAssertEqual(toasts, Array(repeating: "Telegram didn't confirm your story. Check your stories before you post it again.", count: 2))
    }

    private func makeVideoStoryItem(peerId: EnginePeer.Id, id: Int32, duration: Double, timestamp: Int32, picture: TelegramMediaImage? = nil) -> StoryListContextState.Item {
        let resource = LocalFileMediaResource(fileId: Int64(id))
        let file = TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: 0, id: EngineMedia.Id.Id(id)), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024,
            attributes: [.Video(duration: duration, size: PixelDimensions(width: 720, height: 1280), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
            alternativeRepresentations: []
        )
        let story = EngineStoryItem(
            id: id, timestamp: timestamp, expirationTimestamp: timestamp + 86400, media: picture.map { .image($0) } ?? .file(file),
            alternativeMediaList: [], mediaAreas: [], text: "", entities: [],
            views: .init(seenCount: Int(id * 3), reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false),
            privacy: .init(base: .everyone, additionallyIncludePeers: []),
            isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false,
            isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: true,
            myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil
        )
        return StoryListContextState.Item(id: EngineStoryId(peerId: peerId, id: id), storyItem: story, peer: nil)
    }

    func testTheGridOfStoriesLeavesOutRepeatedItemsAndHandsOverRawOnes() throws {
        let account = try self.account().account, peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101)), peer = PeerReference.user(id: 101, accessHash: 12345)
        func first() -> StoryListContextState.Item { makeVideoStoryItem(peerId: peerId, id: 1, duration: 15, timestamp: 1_700_000_000) }
        let second = makeVideoStoryItem(peerId: peerId, id: 2, duration: 3665, timestamp: 1_700_000_060)
        let revision = makeVideoStoryItem(peerId: peerId, id: 1, duration: 45, timestamp: 1_700_000_100)
        func rows(_ list: [StoryListContextState.Item], pinned: [Int32]) -> [LoomRecord] {
            let tiles = StoryTileImages(account: account, thumbnails: LoomMediaImages())
            return (tiles.rows(list, album: peer, grid: (peerId, pinned)).asList ?? []).compactMap { if case let .record(row) = $0 { row } else { nil } }
        }
        XCTAssertEqual(rows([first(), revision, first()], pinned: []).map { $0["seconds"] }, [15, 45])
        let tiles = rows([first(), second, first()], pinned: [2]), fields = ["art", "seenCount", "pinned", "own", "audience", "seconds", "timestamp"]
        XCTAssertEqual(tiles.count, 2)
        XCTAssertEqual(fields.map { tiles.last?[$0] }, [.string("storyTile:\(peerId.toInt64())_0_2"), 6, true, true, "everyone", 3665, 1_700_000_060])
    }

    func testEveryAppAnswersTheViewerPostingAndTheArchive() throws {
        AppHooks.install { nil }
        XCTAssertNotNil(StoriesHooks.restoreStoryCanvas)
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }

    func testAStoryInAChatIsLookedUpAndAMissingOneIsReported() throws {
        let context = try account()
        AppHooks.installChat()
        var missing = 0
        ChatUIHooks.showSingleStory(context, EngineStoryId(peerId: EnginePeer.Id(7), id: 9), nil, { missing += 1 }, Analytics.shared.unresolvedContext())
        waitUntil("the missing story is reported") { missing == 1 }
    }

    func testTheEmojiRuleOfTheMacRunsInTheViewer() {
        XCTAssertEqual(fixingUndefinedEmojies("\u{2665}", entities: []).text, "\u{2764}\u{fe0f}")
    }

    func testTheReplyFieldOfAStoryReportsItsText() throws {
        let context = try account()
        AppHooks.install { nil }
        let session = ChatInteraction(chatLocation: .peer(EnginePeer.Id(0)), context: context)
        defer { session.endEmbeddedSession() }
        var texts: [String] = []
        let observing = (session.presentationUpdates |> deliverOnMainQueue).start(next: { texts.append($0.value.effectiveInput.inputText) })
        defer { observing.dispose() }
        session.update { $0.withUpdatedEffectiveInputState(.init(inputText: "Hello")) }
        XCTAssertTrue(session.context === context)
        waitUntil("the text of the field arrives") { texts.last == "Hello" }
    }
}
