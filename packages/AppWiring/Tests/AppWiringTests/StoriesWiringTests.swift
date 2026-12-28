import AppAnalytics
import AppWiring
import ChatCore
import ChatUI
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
@testable import StoriesUI
import SwiftSignalKit
import TelegramApi
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMediaImages
import TelegramTheme
import XCTest

private final class OwnStories: StoryListContext {
    let state: Signal<StoryListContextState, NoError>
    var loads = 0

    init(_ owner: PeerId) {
        let items = [Int32(1), 3].map { id in
            let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return StoryListContextState.Item(id: StoryId(peerId: owner, id: id), storyItem: EngineStoryItem(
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
        _ = context.account.postbox.transaction { $0.updatePeersInternal([owner], update: { $1 }) }.start()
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

    private func storyPost(_ server: PendingPageServer, _ story: EngineStoryItem? = nil) throws -> StoryPostMedia {
        let context = try account(server: server), people = (1...4).map { wiringUser(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value($0)), "Ada", accessHash: .personal($0)) }
        _ = context.account.postbox.transaction {
            $0.updatePeersInternal(people, update: { $1 })
            $0.replaceContactPeerIds(Set(people.map(\.id)))
        }.start()
        let settings = story.map { StoryPrivacyReason.settings(StoryContentItem(position: nil, dayCounters: nil, peer: nil, storyItem: $0, itemPeer: nil)) }
        let post = StoryPostMedia(context: context, presentation: darkAppearance, reason: settings ?? .upload(TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), EnginePeer(people[0])))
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
        let post = try storyPost(server, makeVideoStoryItem(peerId: PeerId(1), id: 7, duration: 1, timestamp: 1).storyItem)
        var answers: [[Value]] = []
        func press(_ selected: String, _ excluded: [Value], _ now: [Api.PrivacyRule]? = nil) throws {
            let audiences: Value = ["everyone": .list(excluded), "contacts": [], "friends": [], "selected": []]
            let submission: Value = ["sendAs": "", "selected": .string(selected), "audiences": audiences, "screenshots": true, "pin": true]
            post.perform(try XCTUnwrap(LoomActionRequest(.postStory, [submission, "", [], 24, []])), call: LoomCall(trust: .app, token: nil) { answers.append([.string($0)] + $1) })
            guard let now else { return }
            waitUntil("The story is asked for") { server.requestCount == 1 }
            let item = Api.StoryItem.storyItem(.init(flags: 0, id: 7, date: 1, fromId: nil, fwdFrom: nil, expireDate: .max, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: now, views: nil, sentReaction: nil, albums: nil, music: nil))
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

    private func makeVideoStoryItem(peerId: PeerId, id: Int32, duration: Double, timestamp: Int32) -> StoryListContextState.Item {
        let resource = LocalFileMediaResource(fileId: Int64(id))
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: 0, id: MediaId.Id(id)), partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024,
            attributes: [.Video(duration: duration, size: PixelDimensions(width: 720, height: 1280), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
            alternativeRepresentations: []
        )
        let story = EngineStoryItem(
            id: id, timestamp: timestamp, expirationTimestamp: timestamp + 86400, media: .file(file),
            alternativeMediaList: [], mediaAreas: [], text: "", entities: [],
            views: .init(seenCount: Int(id * 3), reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false),
            privacy: .init(base: .everyone, additionallyIncludePeers: []),
            isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false,
            isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: true,
            myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil
        )
        return StoryListContextState.Item(id: StoryId(peerId: peerId, id: id), storyItem: story, peer: nil)
    }

    func testTheGridOfStoriesLeavesOutRepeatedItemsAndHandsOverRawOnes() throws {
        let account = try self.account().account, peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(101)), peer = PeerReference.user(id: 101, accessHash: 12345)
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
        ChatUIHooks.showSingleStory(context, StoryId(peerId: PeerId(7), id: 9), nil, { missing += 1 }, Analytics.shared.unresolvedContext())
        waitUntil("the missing story is reported") { missing == 1 }
    }

    func testTheEmojiRuleOfTheMacRunsInTheViewer() {
        XCTAssertEqual(fixingUndefinedEmojies("\u{2665}", entities: []).text, "\u{2764}\u{fe0f}")
    }

    func testTheReplyFieldOfAStoryReportsItsText() throws {
        let context = try account()
        AppHooks.install { nil }
        let session = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        defer { session.endEmbeddedSession() }
        var texts: [String] = []
        let observing = (session.presentationUpdates |> deliverOnMainQueue).start(next: { texts.append($0.value.effectiveInput.inputText) })
        defer { observing.dispose() }
        session.update { $0.withUpdatedEffectiveInputState(.init(inputText: "Hello")) }
        XCTAssertTrue(session.context === context)
        waitUntil("the text of the field arrives") { texts.last == "Hello" }
    }
}
