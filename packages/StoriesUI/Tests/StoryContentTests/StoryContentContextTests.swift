@_spi(Testing) import AccountTestSupport
import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest
@testable import StoryContent

final class StoryContentContextTests: StoryTestCase {
    private final class List: StoryListContext {
        let current: ValuePromise<State>
        var state: Signal<State, NoError> { current.get() }
        init(_ items: [State.Item]) { current = ValuePromise(Self.state(items)) }
        func loadMore(completion: (() -> Void)?) {}

        static func state(_ items: [State.Item]) -> State {
            State(peerReference: nil, items: items, availableLanguages: [], availableFolders: [], pinnedIds: [], totalCount: items.count, loadMoreToken: nil, isCached: false, hasCache: false, allEntityFiles: [:], isLoading: false)
        }
    }

    private let anna = author(1), boris = author(2), clara = author(3), own = author(100)
    private var loaded: [StoryKey] = []
    private var preloaded: [StoryKey] = []

    private func item(_ id: Int32, at timestamp: Int32 = 0) -> Stories.StoredItem { .item(story(id: id, timestamp: timestamp).storyItem.asStoryItem()) }
    private func placeholder(_ id: Int32) -> Stories.StoredItem { .placeholder(.init(id: id, timestamp: 0, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveItem: false)) }

    private func put(_ stories: [Stories.StoredItem], of peer: EnginePeer, readTo maxReadId: Int32 = 0, in transaction: EngineTestTransaction) {
        transaction.updatePeersInternal([peer._asPeer()]) { $1 }
        transaction.setStoryItems(peerId: peer.id, items: stories.map { EngineStoredStoryEntry(value: EngineCodableEntry($0)!, id: $0.id, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveStream: false) })
        transaction.setPeerStoryState(peerId: peer.id, state: EngineStoredStoryPeerState(entry: EngineCodableEntry(Stories.PeerState(maxReadId: maxReadId))!, maxSeenId: maxReadId))
    }

    private func open(_ fill: @escaping (EngineTestTransaction) -> Void) throws -> Account { try OfflineAccount.open(at: root.path, server: server, ownId: Self.ownId, fill).account }
    private func openPeople() throws -> Account {
        try open { [self] transaction in
            transaction.updatePeersInternal([own._asPeer()]) { $1 }
            put([item(1), item(2), item(3, at: 30)], of: anna, readTo: 1, in: transaction)
            put([item(4), item(5, at: 20)], of: boris, in: transaction)
            put([item(6, at: 10)], of: clara, in: transaction)
            transaction.replaceAllStorySubscriptions(key: .filtered, state: EngineCodableEntry(Stories.SubscriptionsState(opaqueState: "", refreshId: 0, hasMore: false)), peerIds: [clara.id, anna.id, boris.id])
        }
    }

    private func source(_ account: Account, load: @escaping (EngineTestTransaction, [Int32]) -> Void = { _, _ in }) -> StoryContentSource {
        let engine = TelegramEngine(account: account)
        return StoryContentSource(
            account: account, engine: engine, prefersHighQuality: .single(false),
            subscriptions: { engine.messages.storySubscriptions(isHidden: $0, tempKeepNewlyArchived: true) },
            refresh: { [unowned self] peerId, ids in
                loaded += ids.sorted().map { StoryKey(peerId: peerId, id: $0) }
                return engine.messages.debugApplySampleUpdates { load($0, ids) }
            },
            preload: { [unowned self] info in
                preloaded.append(StoryKey(peerId: info.peer.id, id: info.storyId))
                return .complete()
            })
    }

    private func viewer(_ source: StoryContentSource, focus: EnginePeer?, single: Bool = false) throws -> StoryContentContextImpl {
        StoryContentContextImpl(source: source, order: StorySubscriptionOrder(document: try storyStageDocument(), fixedSubscriptionOrder: []), isHidden: false, focusedPeerId: focus?.id, singlePeer: single)
    }

    private func expect(_ context: StoryContentContext, _ focused: StoryKey?, stories: (Int32?, Int32?) = (nil, nil), people: (EnginePeer?, EnginePeer?) = (nil, nil), line: UInt = #line) {
        var found: [String] = []
        let expected = ["\(focused.map { "\($0.peerId.id) \($0.id)" } ?? "none")", "\(stories)", "\((people.0?.id, people.1?.id))"]
        let end = Date().addingTimeInterval(10)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            guard let state = context.stateValue else { continue }
            let slice = state.slice
            found = ["\(slice.map { "\($0.mediaId.peerId.id) \($0.mediaId.id)" } ?? "none")", "\((slice?.previousItemId, slice?.nextItemId))", "\((state.previousSlice?.peer.id, state.nextSlice?.peer.id))"]
        } while found != expected && Date() < end
        XCTAssertEqual(found, expected, line: line)
    }

    private func key(_ peer: EnginePeer, _ id: Int32) -> StoryKey { StoryKey(peerId: peer.id, id: id) }

    private func readMark(_ account: Account, _ peer: EnginePeer) throws -> Int32? { try first(TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.StoryState(id: peer.id)))?.maxReadId }

    func testStoriesOfAPersonStartAtTheFirstUnseenAndStopAtBothEnds() throws {
        let context = try viewer(source(try openPeople()), focus: anna)
        expect(context, key(anna, 2), stories: (1, 3), people: (nil, boris))
        context.navigate(navigation: .item(.next))
        expect(context, key(anna, 3), stories: (2, nil), people: (nil, boris))
        context.navigate(navigation: .item(.next))
        context.navigate(navigation: .item(.previous))
        expect(context, key(anna, 2), stories: (1, 3), people: (nil, boris))
        context.navigate(navigation: .item(.id(9)))
        context.navigate(navigation: .item(.id(1)))
        expect(context, key(anna, 1), stories: (nil, 2), people: (nil, boris))
    }

    func testPeopleFollowOneAnotherAndKeepTheirStory() throws {
        let context = try viewer(source(try openPeople()), focus: boris)
        expect(context, key(boris, 4), stories: (nil, 5), people: (anna, clara))
        context.navigate(navigation: .item(.next))
        expect(context, key(boris, 5), stories: (4, nil), people: (anna, clara))
        context.navigate(navigation: .peer(.next))
        expect(context, key(clara, 6), people: (boris, nil))
        context.navigate(navigation: .peer(.next))
        context.navigate(navigation: .peer(.previous))
        expect(context, key(boris, 5), stories: (4, nil), people: (anna, clara))
        context.navigate(navigation: .peer(.previous))
        expect(context, key(anna, 2), stories: (1, 3), people: (nil, boris))
    }

    func testAPersonSeenToTheEndKeepsThePlaceInTheOrder() throws {
        let account = try openPeople()
        let source = source(account)
        let context = try viewer(source, focus: nil)
        expect(context, key(anna, 2), stories: (1, 3), people: (nil, boris))
        context.markAsSeen(id: EngineStoryId(peerId: anna.id, id: 3))
        _ = try first(source.subscriptions(false) |> filter { [self] in $0.items.map(\.peer.id) == [boris.id, clara.id, anna.id] })
        context.navigate(navigation: .peer(.next))
        expect(context, key(boris, 4), stories: (nil, 5), people: (anna, clara))
        TelegramEngine(account: account).peers.updatePeerStoriesHidden(id: boris.id, isHidden: true)
        expect(context, key(anna, 1), stories: (nil, 2), people: (nil, clara))
    }

    func testTheNextStoriesArePreloadedAcrossPeople() throws {
        let context = try viewer(source(try openPeople()), focus: anna)
        expect(context, key(anna, 2), stories: (1, 3), people: (nil, boris))
        wait("preload") { preloaded.count == 3 }
        XCTAssertEqual(Set(preloaded), [key(anna, 3), key(boris, 4), key(boris, 5)])
    }

    func testMissingStoriesAroundTheFocusedOneAreLoaded() throws {
        let account = try open { [self] in put([placeholder(1), item(2), placeholder(3), placeholder(4), placeholder(5)], of: anna, readTo: 1, in: $0) }
        var stored = Set<Int32>([2])
        let source = source(account) { [self] transaction, ids in
            stored.formUnion(ids)
            put((1 ... 5).map { stored.contains($0) ? item($0) : placeholder($0) }, of: anna, readTo: 1, in: transaction)
        }
        let context = try viewer(source, focus: anna, single: true)
        expect(context, key(anna, 2), stories: (1, 3))
        XCTAssertEqual(loaded, [key(anna, 1), key(anna, 3), key(anna, 4)])
        context.navigate(navigation: .item(.next))
        expect(context, key(anna, 3), stories: (2, 4))
        wait("the next missing story") { loaded.count == 4 }
        context.navigate(navigation: .item(.next))
        expect(context, key(anna, 4), stories: (3, 5))
        XCTAssertEqual(loaded, [key(anna, 1), key(anna, 3), key(anna, 4), key(anna, 5)])
    }

    func testAMissingStoryThatDoesNotArriveIsNotRequestedAgain() throws {
        let account = try open { [self] in put([placeholder(1), item(2), item(3), placeholder(4)], of: anna, readTo: 1, in: $0) }
        let context = try viewer(source(account), focus: anna, single: true)
        expect(context, key(anna, 2), stories: (nil, 3))
        context.navigate(navigation: .item(.next))
        expect(context, key(anna, 3), stories: (2, nil))
        XCTAssertEqual(loaded, [key(anna, 1), key(anna, 4)])
    }

    private func firstStory(of stories: [Stories.StoredItem], arriving: Stories.StoredItem? = nil) throws -> [Int32?] {
        let account = try open { [self] in put(stories, of: anna, in: $0) }
        let context = try viewer(source(account), focus: anna, single: true)
        var answers: [Int32?] = []
        _ = context.firstSlice(within: 1).start(next: { answers.append($0?.item.storyItem.id) })
        if let arriving {
            wait("the first empty state") { context.stateValue != nil }
            XCTAssertEqual(answers, [])
            _ = TelegramEngine(account: account).messages.debugApplySampleUpdates { [self] in put([arriving], of: anna, in: $0) }.start()
        }
        wait("an answer") { !answers.isEmpty }
        return answers
    }

    func testAStoryThatArrivesAfterTheClickStillOpens() throws {
        XCTAssertEqual(try firstStory(of: [placeholder(1)], arriving: item(1)), [1])
    }

    func testAStoryThatNeverArrivesIsAnsweredOnce() throws {
        XCTAssertEqual(try firstStory(of: [placeholder(1)]), [nil])
        XCTAssertEqual(try firstStory(of: [item(1)]), [1])
    }

    func testASingleMissingStoryIsLoadedOnce() throws {
        let account = try open { [self] in $0.updatePeersInternal([anna._asPeer()]) { $1 } }
        let source = source(account) { [self] transaction, ids in
            for id in ids { transaction.setStory(id: EngineStoryId(peerId: anna.id, id: id), value: EngineCodableEntry(item(id))!) }
        }
        let context = SingleStoryContentContextImpl(source: source, storyId: EngineStoryId(peerId: anna.id, id: 7), readGlobally: true)
        expect(context, key(anna, 7))
        XCTAssertEqual(loaded, [key(anna, 7)])
    }

    func testTheSeenMarkMovesForwardOnly() throws {
        let account = try openPeople()
        let source = source(account)
        let context = try viewer(source, focus: anna)
        context.markAsSeen(id: EngineStoryId(peerId: anna.id, id: 3))
        wait("seen") { (try? readMark(account, anna)) == 3 }
        context.markAsSeen(id: EngineStoryId(peerId: anna.id, id: 2))
        SingleStoryContentContextImpl(source: source, storyId: EngineStoryId(peerId: boris.id, id: 5), readGlobally: false).markAsSeen(id: EngineStoryId(peerId: boris.id, id: 5))
        SingleStoryContentContextImpl(source: source, storyId: EngineStoryId(peerId: boris.id, id: 4), readGlobally: true).markAsSeen(id: EngineStoryId(peerId: boris.id, id: 4))
        wait("a single story is seen") { (try? readMark(account, boris)) == 4 }
        XCTAssertEqual(try readMark(account, anna), 3)
    }

    func testAProfileListFollowsTheFocusedStoryAndCountsAViewWithoutTheSeenMark() throws {
        let account = try openPeople()
        func row(_ id: Int32) -> StoryListContextState.Item { .init(id: EngineStoryId(peerId: anna.id, id: id), storyItem: story(id: id).storyItem, peer: nil) }
        let list = List([row(9), row(8), row(7)])
        let context = PeerStoryListContentContextImpl(source: source(account), peerId: anna.id, listContext: list, initialId: 8)
        expect(context, key(anna, 8), stories: (9, 7))
        XCTAssertEqual(context.stateValue?.slice?.item.dayCounters, .init(position: 1, totalCount: 3))
        wait("preload") { preloaded == [key(anna, 7)] }
        list.current.set(List.state([row(10), row(9), row(8), row(7)]))
        wait("the longer list") { context.stateValue?.slice?.totalCount == 4 }
        expect(context, key(anna, 8), stories: (9, 7))
        context.navigate(navigation: .item(.next))
        expect(context, key(anna, 7), stories: (8, nil))
        context.markAsSeen(id: EngineStoryId(peerId: anna.id, id: 7))
        wait("the view is counted") { server.requests.contains(StoryServer.incrementStoryViews(userId: 1, ids: [7])) }
        XCTAssertEqual(try readMark(account, anna), 1)
    }

    func testOnlyEnoughBoostsLiftTheLimitsOfAGroupHoweverItsStoryIsOpened() throws {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(50))
        let group = EnginePeer(TelegramChannel(id: id, accessHash: .personal(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: TelegramChatBannedRights(flags: .banSendVoice, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil))
        for (required, applied, isLifted) in [(nil, nil, false), (0, nil, false), (2, 1, false), (2, 2, true)] as [(Int32?, Int32?, Bool)] {
            let account = try open { [self] transaction in
                transaction.updatePeersInternal([own._asPeer()]) { $1 }
                put([item(1)], of: group, in: transaction)
                transaction.setStory(id: EngineStoryId(peerId: id, id: 1), value: EngineCodableEntry(item(1))!)
                transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied) }
            }
            let row = StoryListContextState.Item(id: EngineStoryId(peerId: id, id: 1), storyItem: story(id: 1).storyItem, peer: nil)
            let contexts: [(String, StoryContentContext)] = [
                ("the feed", try viewer(source(account), focus: group, single: true)),
                ("a link", SingleStoryContentContextImpl(source: source(account), storyId: EngineStoryId(peerId: id, id: 1), readGlobally: false)),
                ("the profile", PeerStoryListContentContextImpl(source: source(account), peerId: id, listContext: List([row]), initialId: 1)),
            ]
            for (place, context) in contexts {
                expect(context, key(group, 1))
                XCTAssertEqual(context.stateValue?.slice?.additionalPeerData.canAvoidRestrictions, isLifted, "\(place), \(required ?? -1)")
            }
        }
    }

    func testViewsOfOwnStoriesAreRefreshed() throws {
        let account = try open { [self] in put([item(1), item(2)], of: own, in: $0) }
        let context = try viewer(source(account), focus: own, single: true)
        expect(context, key(own, 1), stories: (nil, 2))
        wait("views") { server.requests.contains(StoryServer.getStoriesViews(userId: 100, ids: [1, 2])) }
    }
}
