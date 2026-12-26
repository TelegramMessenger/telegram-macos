import LoomCore
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomTelegramReadModelsTests: XCTestCase {
    private static let visible = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
    func testStoryPostsIgnoreReadsEditsAndDeletionOfTheNewestStory() {
        func makeStory(_ id: Int32, text: String = "Story") -> EngineStoryItem {
            let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: Int64(id)),
                                           representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            return EngineStoryItem(id: id, timestamp: id, expirationTimestamp: 3600, media: EngineMedia(media),
                                   alternativeMediaList: [], mediaAreas: [], text: text, entities: [], views: nil, privacy: nil,
                                   isPinned: true, isExpired: false, isPublic: false, isPending: false, isCloseFriends: true,
                                   isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false,
                                   isMy: false, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
        }
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let input = ValuePipe<([EngineStoryItem], Int32)>()
        let stream = loomStoryPostedEvents(input.signal(), peerId: peer)
        var events: [Value] = []
        let first = stream.start(next: { events.append($0) })
        let old = makeStory(1)
        let latest = makeStory(2)
        let next = makeStory(3)
        input.putNext(([], 0))
        input.putNext(([old, latest], 0))
        input.putNext(([old, latest], 1))
        input.putNext(([old, latest], 2))
        input.putNext(([makeStory(1, text: "Previous"), latest], 2))
        input.putNext(([old, makeStory(2, text: "Edited")], 2))
        XCTAssertEqual(events.count, 1)
        var independent = 0
        let second = stream.start(next: { _ in independent += 1 })
        input.putNext(([old, latest], 2))
        second.dispose()
        input.putNext(([old], 2))
        input.putNext(([old, next], 2))
        input.putNext(([], 3))
        first.dispose()
        input.putNext(([makeStory(4)], 3))
        XCTAssertEqual(independent, 1)
        XCTAssertEqual(events.count, 2)
        for (event, story) in zip(events, [latest, next]) {
            guard case let .record(fields) = event else { return XCTFail("Expected a story post") }
            XCTAssertEqual(fields["kind"], "storyPosted")
            XCTAssertEqual(fields["peerId"], "peer:0:7")
            XCTAssertEqual(fields["storyId"], .int(Int(story.id)))
            XCTAssertEqual(fields["story"], project(story))
            XCTAssertEqual(fields["isCloseFriends"], .bool(story.isCloseFriends))
            XCTAssertEqual(fields["isPinned"], .bool(story.isPinned))
        }
    }

    func testMessageCounterPageEndsAtTheLargestCursor() {
        XCTAssertEqual(loomMessageCounterStartId(after: nil), 1)
        XCTAssertEqual(loomMessageCounterStartId(after: 41), 42)
        XCTAssertEqual(loomMessageCounterStartId(after: .max - 1), .max)
        XCTAssertNil(loomMessageCounterStartId(after: .max))
    }

    func testOneOffReadContextLivesUntilItsSubscriptionIsDisposed() {
        final class Context {
            let updates = ValuePipe<Int>()
            var state: Signal<Int, NoError> { updates.signal() }
        }
        weak var held: Context?
        var values: [Int] = []
        let disposable: Disposable = {
            let context = Context()
            held = context
            return loomContextState(context, \.state).start(next: { values.append($0) })
        }()
        held?.updates.putNext(1)
        XCTAssertEqual(values, [1])
        disposable.dispose()
        XCTAssertNil(held)
    }

    func testMissingUnreadFolderClearsThePageAndCancelsItsHistoryRead() {
        let filters = ValuePipe<[ChatListFilter]>()
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [.groups], excludeMuted: false,
                                      excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil)
        let folder = ChatListFilter.filter(id: 7, title: ChatFolderTitle(text: "Selected", entities: [], enableAnimations: false), emoticon: nil, data: data)
        let entry = eventEntry(1)
        var stops = 0
        var pages: [Int] = []
        let read = loomUnreadFolderEntries(filters.signal(), folderId: 7) { _ in .single([entry]) }
        |> mapToSignal { entries -> Signal<Int, NoError> in
            guard !entries.isEmpty else { return .single(0) }
            return Signal { subscriber in
                subscriber.putNext(entries.count)
                return ActionDisposable { stops += 1 }
            }
        }
        let disposable = read.start(next: { pages.append($0) })
        filters.putNext([])
        filters.putNext([folder])
        filters.putNext([])
        filters.putNext([])
        XCTAssertEqual(pages, [0, 1, 0])
        XCTAssertEqual(stops, 1)
        filters.putNext([folder])
        XCTAssertEqual(pages, [0, 1, 0, 1])
        disposable.dispose()
        XCTAssertEqual(stops, 2)
    }

    func testLiveFolderPagesKeepTheirSubscriptionUntilTheSelectionChanges() {
        let filters = ValuePipe<[ChatListFilter]>()
        let updates = ValuePipe<Value>()
        var starts = 0
        var stops = 0
        let pages = loomFolderPage(filters.signal(), folderId: 7) { _ in
            starts += 1
            return updates.signal() |> afterDisposed { stops += 1 }
        }
        let missing: Value = .record(["items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false),
                                      "isLoading": .bool(false), "nextCursor": .null])
        var first: [Value] = []
        var second: [Value] = []
        let a = pages.start(next: { first.append($0) })
        var data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [.groups], excludeMuted: true,
                                      excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil)
        func folder(_ id: Int32, _ title: String) -> ChatListFilter {
            .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: data)
        }
        filters.putNext([])
        filters.putNext([folder(8, "Other")])
        filters.putNext([folder(7, "Selected")])
        updates.putNext(.int(1))
        let b = pages.start(next: { second.append($0) })
        data.isShared = true
        for _ in 0..<10 { filters.putNext([folder(8, "Other"), folder(7, "Renamed")]) }
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 0)
        updates.putNext(.int(2))
        b.dispose()
        data.excludeMuted = false
        filters.putNext([folder(7, "Updated")])
        XCTAssertEqual(starts, 3)
        XCTAssertEqual(stops, 2)
        filters.putNext([])
        updates.putNext(.int(3))
        filters.putNext([folder(7, "Restored")])
        updates.putNext(.int(4))
        a.dispose()
        XCTAssertEqual(first, [missing, .int(1), .int(2), missing, .int(4)])
        XCTAssertEqual(second, [.int(2)])
        XCTAssertEqual(starts, 4)
        XCTAssertEqual(stops, 4)
    }

    func testLiveFolderPredicateRefreshesMembershipPinsAndExclusions() {
        let first = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let second = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(8))
        let filters = ValuePipe<[ChatListFilter]>()
        var predicates: [ChatListFilterPredicate] = []
        let subscription = loomFolderPage(filters.signal(), folderId: 1) { predicate in
            predicates.append(predicate)
            return .never()
        }.start()
        var data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false,
                                      excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil)
        func send() {
            filters.putNext([.filter(id: 1, title: ChatFolderTitle(text: "Folder", entities: [], enableAnimations: false), emoticon: nil, data: data)])
        }
        _ = data.includePeers.addPinnedPeer(first)
        send()
        data.excludeArchived = true
        send()
        _ = data.includePeers.removePeer(first)
        _ = data.includePeers.addPeer(second)
        data.excludePeers = [first]
        send()
        filters.putNext([])
        send()
        subscription.dispose()
        XCTAssertEqual(predicates.map(\.includePeerIds), [[first], [first], [second], [second]])
        XCTAssertEqual(predicates.map(\.pinnedPeerIds), [[first], [first], [], []])
        XCTAssertEqual(predicates.map(\.excludePeerIds), [[], [], [first], [first]])
        XCTAssertEqual(predicates.map(\.includeAdditionalPeerGroupIds), [[Namespaces.PeerGroup.archive], [], [], []])
    }

    func testFolderReadOnlyRestartsWhenItsPredicateChanges() {
        let filters = ValuePipe<[ChatListFilter]>()
        var subscriptions = 0
        var stops = 0
        var missing = 0
        let read = loomUnreadFolderEntries(filters.signal(), folderId: 7) { _ in
            Signal { _ in
                subscriptions += 1
                return ActionDisposable { stops += 1 }
            }
        }
        let disposable = read.start(next: { entries in
            XCTAssertTrue(entries.isEmpty)
            missing += 1
        })
        var data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [.groups], excludeMuted: false,
                                      excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil)
        func folder(_ id: Int32, _ name: String) -> ChatListFilter {
            .filter(id: id, title: ChatFolderTitle(text: name, entities: [], enableAnimations: false), emoticon: nil, data: data)
        }
        filters.putNext([])
        filters.putNext([folder(8, "Other")])
        XCTAssertEqual(missing, 1)
        filters.putNext([folder(7, "Selected")])
        filters.putNext([folder(8, "Other"), folder(7, "Renamed")])
        data.isShared = true
        data.hasSharedLinks = true
        filters.putNext([folder(7, "Shared")])
        XCTAssertEqual(subscriptions, 1)
        XCTAssertEqual(stops, 0)
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        for change in 0..<7 {
            switch change {
            case 0: data.excludeRead = true
            case 1: data.excludeMuted = true
            case 2: data.excludeArchived = true
            case 3: data.categories.insert(.contacts)
            case 4: _ = data.includePeers.addPeer(peer)
            case 5: _ = data.includePeers.addPinnedPeer(peer)
            default: data.excludePeers = [PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4))]
            }
            filters.putNext([folder(7, "Selected")])
            XCTAssertEqual(subscriptions, change + 2)
        }
        filters.putNext([])
        XCTAssertEqual(stops, 8)
        XCTAssertEqual(missing, 2)
        filters.putNext([folder(7, "Restored")])
        disposable.dispose()
        filters.putNext([folder(7, "Closed")])
        XCTAssertEqual(subscriptions, 9)
        XCTAssertEqual(stops, 9)
    }

    func testPagedReadLoadsUntilTheRequestedRowsArrive() {
        let states = ValuePipe<(rows: [Int], isLoading: Bool, canLoadMore: Bool)>()
        var loads = 0
        var result: [Int] = []
        let disposable = loomFilledRows(states.signal(), offset: 2, count: 2, loadMore: { loads += 1 })
            .start(next: { rows, _ in result = rows })
        states.putNext((rows: [], isLoading: false, canLoadMore: true))
        states.putNext((rows: [], isLoading: true, canLoadMore: true))
        states.putNext((rows: [1, 2, 3], isLoading: false, canLoadMore: true))
        XCTAssertEqual(result, [])
        states.putNext((rows: [1, 2, 3, 4], isLoading: false, canLoadMore: true))
        XCTAssertEqual(result, [1, 2, 3, 4])
        XCTAssertEqual(loads, 2)
        disposable.dispose()
    }

    func testEngineIdentifiersAndCursorsPreserveReadBounds() {
        for ns: Int32 in [0, 1, 2, 3, 7] {
            for number: Int64 in [-1, 0, 1, 5_000_000_000, 0x00ff_ffff_ffff_ffff] {
                let peer = PeerId(namespace: ._internalFromInt32Value(ns), id: ._internalFromInt64Value(number))
                let valid = ns <= 2 && number > 0
                XCTAssertEqual(project(peer), valid ? .string("peer:\(ns):\(number)") : .null)
                for namespace: Int32 in [-1, 0, 1, 2, 3, 10, 11] {
                    for id: Int32 in [.min, -1, 0, 1, .max] {
                        let message = MessageId(peerId: peer, namespace: namespace, id: id)
                        let allowed = valid && (0...10).contains(namespace) && namespace != 2 && id > 0
                        XCTAssertEqual(project(message), allowed ? .string("message:\(ns):\(number):\(namespace):\(id)") : .null)
                    }
                }
            }
        }
        for ns: Int32 in [-1, 0, 1, 8, 9, 10, 11, 15, 16] {
            for id: Int64 in [.min, -1, 0, 1, .max] {
                let allowed = (0...15).contains(ns) && ns != 9 && ns != 10 && id != 0
                XCTAssertEqual(project(MediaId(namespace: ns, id: id)), allowed ? .string("media:\(ns):\(id)") : .null)
            }
        }
        XCTAssertNil(makeMessageCursor(textEntry(0, 7, "")))
        XCTAssertNil(makeMessageCursor(textEntry(8, 0, "")))
        XCTAssertEqual(makeMessageCursor(textEntry(8, 7, ""))?.string, "m:0:8:0:7:7")
        for number: Int64 in [0, 1, 5_000_000_000] {
            guard case let .MessageEntry(data) = eventEntry(number, renderedId: 2) else { return XCTFail() }
            XCTAssertEqual(makeChatCursor(data)?.string, number == 0 ? nil : "c:0:\(number):-1:0:7:800")
        }
    }

    func testProjectedStringsStopAtCharacterBoundaries() {
        for text in ["", "Alice", "🇦🇪", "e\u{301}", "🐈‍⬛", "a\r\nb"] { XCTAssertEqual(project(text), .string(text)) }
        let ascii = String(repeating: "x", count: 16_384)
        let combined = String(repeating: "e\u{301}", count: 16_383) + "👩🏻‍🎓"
        for limit in [ascii, combined] {
            XCTAssertEqual(project(limit), .string(limit))
            XCTAssertEqual(project(limit + "🐈‍⬛z"), .string(limit))
        }
    }

    func testMapProjectsEachKeyOnceAndOnlyProjectsVisibleValues() {
        let input = Dictionary(uniqueKeysWithValues: (0..<255).map { ($0, $0) })
        var keys = 0
        var values: [String] = []
        let result = projectMap(input, key: { id in
            keys += 1
            return String(id)
        }, value: { value in
            values.append(String(value))
            return .int(value)
        })
        let expected = input.keys.map { String($0) }.sorted().prefix(200)
        XCTAssertEqual(keys, input.count)
        XCTAssertEqual(values, Array(expected))
        XCTAssertEqual(result, .record(Dictionary(uniqueKeysWithValues: expected.map { ($0, .int(Int($0) ?? -1)) })))
    }

    func testListProjectionVisitsTheFirstTwoHundredSlotsOnceAndSkipsOnlyNulls() {
        let values: [Value] = [.null, .bool(false), .int(0), .double(0), .string(""), .list([]), .record(["id": .null])]
        var visits: [Int] = []
        let list = projectList(0..<250) { index in
            visits.append(index)
            return values[index % values.count]
        }
        XCTAssertEqual(visits, Array(0..<200))
        let expected = (0..<200).filter { !$0.isMultiple(of: values.count) }.map { values[$0 % values.count] }
        XCTAssertEqual(list, .list(expected))
        XCTAssertEqual(projectList([Int](), project), .list([]))
        XCTAssertEqual(projectList(Array(0...200)) { $0 == 200 ? .int(1) : .null }, .list([]))
    }

    func testPeerMapSkipsInvalidIdsBeforeTakingThePage() {
        let input = Dictionary(uniqueKeysWithValues: (0...200).map { number in
            (PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64(number))), number)
        })
        let result = projectPeerMap(input, value: project)
        let expected = Dictionary(uniqueKeysWithValues: (1...200).map { ("peer:0:\($0)", Value.int($0)) })
        XCTAssertEqual(result, .record(expected))
    }

    func testRecentTextRetainsOnlySelectedHistoriesAndWaitsForNewPeers() {
        let a = textEntry(1, 1, "a")
        let b = textEntry(2, 2, "b")
        let c = textEntry(3, 3, "c")
        let ids = [a, b, c].map { $0.message.id.peerId }
        let selection = ValuePipe<[PeerId]>()
        var streams: [PeerId: ValuePipe<[MessageHistoryEntry]>] = [:]
        var starts: [PeerId] = []
        var stops: [PeerId] = []
        var pages: [Value] = []
        let request = recentTextPages(selection.signal(), count: 10, visibility: Self.visible) { id in
            let stream = ValuePipe<[MessageHistoryEntry]>()
            streams[id] = stream
            starts.append(id)
            return stream.signal() |> afterDisposed { stops.append(id) }
        }.start(next: { pages.append($0) })
        selection.putNext([ids[0], ids[1]])
        streams[ids[0]]?.putNext([a])
        streams[ids[1]]?.putNext([b])
        let old = streams[ids[0]]
        selection.putNext([ids[1], ids[2]])
        selection.putNext([ids[1], ids[2]])
        XCTAssertEqual(starts, ids)
        XCTAssertEqual(stops, [ids[0]])
        XCTAssertEqual(pages, [.list([project(b), project(a)])])
        streams[ids[2]]?.putNext([c])
        XCTAssertEqual(pages.last, .list([project(c), project(b)]))
        selection.putNext([ids[1]])
        XCTAssertEqual(pages.last, .list([project(b)]))
        selection.putNext([])
        XCTAssertEqual(pages.last, .list([]))
        XCTAssertEqual(stops, [ids[0], ids[2], ids[1]])
        selection.putNext([ids[0]])
        old?.putNext([a])
        XCTAssertEqual(pages.count, 4)
        streams[ids[0]]?.putNext([a])
        XCTAssertEqual(pages.last, .list([project(a)]))
        request.dispose()
        selection.putNext(ids)
        streams[ids[0]]?.putNext([b])
        XCTAssertEqual(pages.count, 5)
        XCTAssertEqual(starts, ids + [ids[0]])
        XCTAssertEqual(stops.last, ids[0])
        XCTAssertEqual(stops.count, 4)
    }

    func testRecentTextSkipsRepeatedSnapshotsButPreservesEditsAndReadChanges() {
        let entry = textEntry(1, 1, "first")
        let edited = textEntry(1, 1, "edited")
        let unread = MessageHistoryEntry(message: edited.message, isRead: false, location: nil, monthLocation: nil, attributes: edited.attributes)
        let stream = ValuePipe<[MessageHistoryEntry]>()
        var visits = 0
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in
            visits += 1
            return true
        }
        var pages: [Value] = []
        let request = recentTextPages(.single([entry.message.id.peerId]), count: 1, visibility: visibility) { _ in
            stream.signal()
        }.start(next: { pages.append($0) })
        for item in [entry, entry, edited, unread, unread] { stream.putNext([item]) }
        stream.putNext([])
        stream.putNext([])
        request.dispose()
        XCTAssertEqual(visits, 3)
        XCTAssertEqual(pages, [.list([project(entry)]), .list([project(edited)]), .list([project(unread)]), .list([])])
    }

    func testRecentTextDropsReplacedPagesDuringProjection() {
        let selection = ValuePipe<[PeerId]>()
        let first = textEntry(1, 1, "first")
        let second = textEntry(2, 2, "second")
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { peer in
            if peer == first.message.id.peerId { selection.putNext([second.message.id.peerId]) }
            return true
        }
        var pages: [Value] = []
        let request = recentTextPages(selection.signal(), count: 1, visibility: visibility) { peer in
            .single([peer == first.message.id.peerId ? first : second])
        }.start(next: { pages.append($0) })
        selection.putNext([first.message.id.peerId])
        request.dispose()
        XCTAssertEqual(pages, [.list([project(second)])])
    }

    func testRecentTextCompletesAfterSynchronousReadsAndReleasesTheLastSnapshot() {
        let visibility = Self.visible
        var completions = 0
        var rows = 0
        weak var retained: Message?
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let pages = recentTextPages(.single([id]), count: 1, visibility: visibility) { _ in
            let entry = self.textEntry(1, 1, "hello")
            retained = entry.message
            return .single([entry])
        }
        for _ in 0..<2 {
            let request = pages.start(next: { value in
                rows += value.asList?.count ?? 0
            }, completed: { completions += 1 })
            XCTAssertNil(retained)
            request.dispose()
        }
        XCTAssertEqual(rows, 2)
        XCTAssertEqual(completions, 2)
    }

    func testRecentTextSkipsBlankMessagesWithoutTrimmingVisibleText() {
        let texts = (0...127).compactMap(UnicodeScalar.init).map(String.init) + ["", " ", "\t\r\n", "\u{a0}\u{1680}\u{2000}\u{2028}\u{2029}\u{3000}",
                     "\u{200b}", "\u{feff}", " \u{301}", "  A  ", " \n🐈‍⬛\t", String(repeating: " ", count: 4096) + "é"]
        let history = texts.enumerated().map { textEntry(1, Int32($0.offset + 1), $0.element) }.reversed()
        let expected = history.filter { !$0.message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        XCTAssertEqual(recentTextPage([Array(history)], count: 200, visibility: Self.visible), .list(expected.map(project)))
    }

    func testUnreadPageMatchesStableOrderingAfterEveryChat() {
        func batch(_ peer: Int64, _ times: [Int32]) -> [Message] { times.map { textEntry(peer, $0, "peer \(peer)").message } }
        let batches = [[], batch(2, [100, 97, 87, 80]), batch(1, [100, 99, 97, 92]), [],
                       batch(3, [60, 50]), batch(4, [102, 101, 100, 99]), batch(5, [96]), batch(6, [30, 20])]
        for limit in [1, 2, 3, 5, 8, 12, 30] {
            var page: [Message] = []
            var all: [Message] = []
            for batch in batches {
                all.append(contentsOf: batch)
                mergeUnreadMessages(batch, into: &page, limit: limit)
                let expected = all.sorted { $0.index > $1.index }.prefix(limit)
                XCTAssertEqual(page.map(\.index), expected.map(\.index))
            }
        }
    }

    func testRecentTextMergesInterleavedHistoriesInStableOrderUntilTheVisibleLimit() {
        var histories: [[MessageHistoryEntry]] = []
        for peer in 1...10 {
            var entries: [MessageHistoryEntry] = []
            for time in (1...40).reversed() {
                let text = (time + peer).isMultiple(of: 3) ? "" : "row \(peer) \(time)"
                entries.append(textEntry(Int64(peer), Int32(time), text))
            }
            histories.append(entries)
        }
        histories.insert([], at: 1)
        histories.insert([textEntry(4, 40, "earlier input"), textEntry(4, 40, "next input")], at: 2)
        for shuffled in [false, true] {
            if shuffled { histories[0].swapAt(1, 35) }
            let sorted = histories.joined().sorted { $0.index > $1.index }
            for count in [1, 20, 200] {
                var expected: [Value] = []
                var visits: [PeerId] = []
                for entry in sorted {
                    visits.append(entry.message.id.peerId)
                    if entry.message.id.peerId.id._internalGetInt64Value() != 9 && !entry.message.text.isEmpty {
                        expected.append(project(entry))
                        if expected.count == count { break }
                    }
                }
                var seen: [PeerId] = []
                let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { peer in
                    seen.append(peer)
                    return peer.id._internalGetInt64Value() != 9
                }
                XCTAssertEqual(recentTextPage(histories, count: count, visibility: visibility), .list(expected))
                XCTAssertEqual(seen, visits)
            }
        }
    }

    func testRecentTextStopsAtFullPageAndKeepsVisibleMessagesInIndexOrder() {
        let newest = textEntry(1, 40, "newest")
        let second = textEntry(2, 30, "second")
        let sameIndex = textEntry(2, 30, "third")
        let histories = [
            [textEntry(1, 60, "\t\n\u{2003}"), newest, textEntry(1, 5, "last")],
            [textEntry(3, 70, "hidden"), textEntry(0, 50, "invalid"), second, sameIndex],
            []
        ]
        var checks = 0
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { id in
            checks += 1
            return id.id._internalGetInt64Value() != 3
        }
        XCTAssertEqual(recentTextPage(histories, count: 2, visibility: visibility), .list([project(newest), project(second)]))
        XCTAssertEqual(checks, 5)
        XCTAssertEqual(recentTextPage(histories, count: 0, visibility: visibility), .list([]))
        XCTAssertEqual(checks, 5)
        XCTAssertEqual(recentTextPage(histories, count: 10, visibility: visibility),
                       .list([project(newest), project(second), project(sameIndex), project(histories[0][2])]))
        XCTAssertEqual(recentTextPage([], count: 40, visibility: visibility), .list([]))
        let long = (1...205).map { textEntry(1, Int32($0), "text") }
        XCTAssertEqual(recentTextPage([long], count: 205, visibility: visibility), .list(long.reversed().prefix(200).map(project)))
    }

    func testRankedMediaSearchKeepsMatchingEngineMessagesOnly() {
        let tags: [MessageTags] = [[.photo, .photoOrVideo], [.video, .photoOrVideo], .file, .music, .gif, .polls,
                                   .voice, .voiceOrInstantVideo, .webPage, [], .roundVideo, .pinned, .liveLocation]
        var messages = tags.enumerated().map { index, tags in textEntry(1, Int32(index + 1), "match", tags: tags).message }
        messages.append(textEntry(2, 11, "match", tags: .photo).message)
        messages.append(textEntry(3, 12, "match", tags: .photo).message)
        let visible = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { $0.id._internalGetInt64Value() != 2 }
        let cases: [(String, [Int])] = [("photos", [1]), ("videos", [2]), ("media", [2, 1]), ("files", [3]),
                                        ("music", [4]), ("gifs", [5]), ("polls", [6]), ("voice", [7]),
                                        ("voiceOrVideo", [11, 8, 7]), ("links", [9]), ("roundVideos", [11]),
                                        ("pinned", [12]), ("liveLocations", [13]), ("all", Array((1...13).reversed()))]
        for (filter, ids) in cases {
            let done = expectation(description: filter)
            rankMessages(messages, query: "match", allowedPeers: [messages[0].id.peerId, messages[tags.count].id.peerId], filter: filter,
                         minDate: nil, maxDate: nil, count: 20, offset: 0, visibility: visible) { page in
                defer { done.fulfill() }
                guard case let .record(fields) = page, case let .list(items)? = fields["items"] else { return XCTFail("Missing ranked page") }
                let actual = items.compactMap { item -> Value? in
                    guard case let .record(hit) = item, case let .record(message)? = hit["message"] else { return nil }
                    return message["id"]
                }
                XCTAssertEqual(actual, ids.map { .string("message:0:1:0:\($0)") }, filter)
                XCTAssertEqual(fields["totalScanned"], .int(ids.count), filter)
            }
        }
        waitForExpectations(timeout: 5)
    }

    func testDisposingQueuedRankedSearchReleasesMessagesAndSkipsProjection() {
        let queue = DispatchQueue(label: "ranked search test")
        let visits = Atomic<Int>(value: 0)
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in
            _ = visits.modify { $0 + 1 }
            return true
        }
        weak var pending: Message?
        func enqueue() -> Disposable {
            let message = textEntry(1, 1, "match").message
            pending = message
            return rankMessages([message], query: "match", allowedPeers: nil, filter: "all", minDate: nil, maxDate: nil,
                                count: 10, offset: 0, visibility: visibility, queue: queue) { _ in
                XCTFail("A cancelled search delivered a page")
            }
        }
        queue.suspend()
        let request = enqueue()
        XCTAssertNotNil(pending)
        request.dispose()
        XCTAssertNil(pending)
        queue.resume()
        queue.sync {}
        XCTAssertEqual(visits.with { $0 }, 0)
    }

    func testCancellingRankedSearchDuringPreparationSkipsTheReply() {
        let queue = DispatchQueue(label: "ranked preparation test")
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in
            started.signal()
            XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
            return true
        }
        let message = textEntry(1, 1, "match").message
        let request = rankMessages([message], query: "match", allowedPeers: nil, filter: "all", minDate: nil, maxDate: nil,
                                   count: 10, offset: 0, visibility: visibility, queue: queue) { _ in
            XCTFail("A cancelled search delivered a page")
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        request.dispose()
        resume.signal()
        queue.sync {}
    }

    func testRankedSearchOnlyBuildsAuthorsOnTheRequestedPage() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let author = makeUser(peerId, "Lee", nil)
        let original = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(original) }
        var projections = 0
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: original.peerDisplayTitle, peerDisplayLetters: { _ in
            projections += 1
            return ["L"]
        }))
        let other = contact(2, "Other")._asPeer()
        let messages = (1...100).map { index in
            textEntry(1, Int32(index), index <= 80 ? "match" : "other", author: index <= 5 ? author : other).message
        }
        let done = expectation(description: "ranked page")
        rankMessages(messages, query: "match", allowedPeers: nil, filter: "all", minDate: nil, maxDate: nil,
                     count: 10, offset: 75, visibility: Self.visible) { page in
            defer { done.fulfill() }
            guard case let .record(fields) = page, case let .list(hits)? = fields["items"] else { return XCTFail("Missing ranked page") }
            XCTAssertEqual(fields["totalScanned"], .int(100))
            XCTAssertEqual(fields["nextCursor"], .null)
            XCTAssertEqual(hits.count, 5)
            XCTAssertEqual(projections, 1)
            for (hit, message) in zip(hits, messages.prefix(5).reversed()) {
                guard case let .record(record) = hit else { return XCTFail("Missing hit") }
                XCTAssertEqual(record["message"], project(message))
            }
        }
        waitForExpectations(timeout: 5)
    }

    private func textEntry(_ peer: Int64, _ timestamp: Int32, _ text: String, messageId: Int32? = nil, tags: MessageTags = [], author: Peer? = nil, attributes: [MessageAttribute] = []) -> MessageHistoryEntry {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peer))
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: messageId ?? timestamp),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming],
                              tags: tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text,
                              attributes: attributes, media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
    }

    func testPrivateSharesAreTheTotalWithoutThePublicOnes() {
        for (total, publicShares, expected) in [(12, 5, 7), (12, 0, 12), (3, 5, 0)] {
            XCTAssertEqual(LoomAppDataAccountBackend.privateShares(total: total, publicShares: publicShares), expected)
        }
    }

    func testPublicForwardsKeepTheirShareCount() {
        for (attributes, shares) in [([ForwardCountMessageAttribute(count: 2)], 2), ([ForwardCountMessageAttribute(count: 0)], 0), ([], 0)] as [([MessageAttribute], Int)] {
            let message = EngineMessage(textEntry(7, 1, "Post", attributes: attributes).message)
            guard case let .record(record) = LoomAppDataAccountBackend.forwardRecord(.message(message), avatarName: { _ in "" }).value else { return XCTFail("Missing forward") }
            XCTAssertEqual(record["shares"], .int(shares))
        }
    }

    func testEngineAndMemberPresenceKeepHiddenFlagsAndLastSeenTimes() {
        let cases: [(EnginePeer.Presence.Status, String, Bool, Int?)] = [
            (.longTimeAgo, "offline", false, nil),
            (.recently(isHidden: false), "recently", false, nil),
            (.recently(isHidden: true), "recently", true, nil),
            (.lastWeek(isHidden: false), "lastWeek", false, nil),
            (.lastWeek(isHidden: true), "lastWeek", true, nil),
            (.lastMonth(isHidden: false), "lastMonth", false, nil),
            (.lastMonth(isHidden: true), "lastMonth", true, nil),
            (.present(until: 42), "lastSeen", false, 42),
            (.present(until: .max), "online", false, Int(Int32.max))
        ]
        for (status, name, hidden, time) in cases {
            let presence = EnginePeer.Presence(status: status, lastActivity: 1234)
            let expected = Value.record(["status": .string(name), "isHidden": .bool(hidden),
                                         "isOnline": .bool(name == "online"), "lastSeenAt": time.map(Value.int) ?? .null])
            XCTAssertEqual(projectPresence(presence), expected)
            XCTAssertEqual(projectRawPresence(presence._asPresence()), expected)
        }
    }

    func testDocumentRecordsCarryTheFactsOfThePresenceAndKeepTheHiddenMark() {
        XCTAssertEqual(LoomAppDataRecords.presence(nil), .null)
        XCTAssertEqual(LoomAppDataRecords.presence(EnginePeer.Presence(status: .longTimeAgo, lastActivity: 5)), .record(["status": .string("none")]))
        XCTAssertEqual(LoomAppDataRecords.presence(EnginePeer.Presence(status: .present(until: 80), lastActivity: 5)),
                       .record(["status": .string("present"), "timestamp": .int(80)]))
        XCTAssertEqual(LoomAppDataRecords.presence(EnginePeer.Presence(status: .recently(isHidden: true), lastActivity: 5)),
                       .record(["status": .string("recently"), "lastActivity": .int(5), "hidden": .bool(true)]))
        XCTAssertEqual(LoomAppDataRecords.presence(EnginePeer.Presence(status: .lastMonth(isHidden: false), lastActivity: 5)),
                       .record(["status": .string("lastMonth"), "hidden": .bool(false)]))
    }

    func testPresenceRecordsFollowTheServerClockAndTheThirtySecondGrace() {
        let now: Int32 = 1_800_000_000
        func record(_ status: EnginePeer.Presence.Status, activity: Int32 = 0, difference: TimeInterval = 0) -> Value {
            projectPresence(EnginePeer.Presence(status: status, lastActivity: activity), timeDifference: difference, relativeTo: now)
        }
        func fields(_ status: String, online: Bool, hidden: Bool = false, at: Int32? = nil) -> Value {
            .record(["status": .string(status), "isHidden": .bool(hidden), "isOnline": .bool(online), "lastSeenAt": at.map { .int(Int($0)) } ?? .null])
        }
        XCTAssertEqual(record(.present(until: now + 100), difference: 200), fields("lastSeen", online: false, at: now + 100))
        XCTAssertEqual(record(.present(until: now + 100)), fields("online", online: true, at: now + 100))
        XCTAssertEqual(record(.recently(isHidden: false), activity: now - 30), fields("online", online: true, at: now))
        XCTAssertEqual(record(.recently(isHidden: true), activity: now - 31), fields("recently", online: false, hidden: true))
        XCTAssertEqual(projectRawPresence(TelegramUserPresence(status: .present(until: now + 100), lastActivity: 0), timeDifference: 200, relativeTo: now),
                       fields("lastSeen", online: false, at: now + 100))
        XCTAssertEqual(record(.recently(isHidden: true), activity: now - 10), fields("online", online: true, at: now + 20))
    }

    private func makeUser(_ id: PeerId, _ first: String?, _ last: String?, photo: [TelegramMediaImageRepresentation] = []) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: photo,
                     botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
                     nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private func contact(_ number: Int64, _ first: String) -> EnginePeer {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(number))
        return .user(makeUser(id, first, nil))
    }

    func testDisposingQueuedAnalyticsReleasesInputsAndSkipsTheReply() {
        let queue = DispatchQueue(label: "analytics disposal test")
        let calls = Atomic<Int>(value: 0)
        weak var pending: Message?
        weak var receiver: NSObject?
        func enqueue() -> Disposable {
            let message = textEntry(1, 1, "draft").message
            let token = NSObject()
            pending = message
            receiver = token
            return analyzeMessages([message], peerId: message.id.peerId, from: nil, to: nil, maxMessages: 10, topWordsLimit: 2, queue: queue) { _ in
                withExtendedLifetime(token) { _ = calls.modify { $0 + 1 } }
            }
        }
        queue.suspend()
        let request = enqueue()
        XCTAssertNotNil(pending)
        XCTAssertNotNil(receiver)
        request.dispose()
        XCTAssertNil(pending)
        XCTAssertNil(receiver)
        queue.resume()
        queue.sync {}
        XCTAssertEqual(calls.with { $0 }, 0)
    }

    func testQueuedAnalyticsKeepsDateAndWordLimits() {
        let queue = DispatchQueue(label: "analytics result test")
        let messages = (1...4).map { textEntry(1, Int32($0), "one two two").message }
        let results = Atomic<[Value]>(value: [])
        let request = analyzeMessages(messages, peerId: messages[0].id.peerId, from: 2, to: 3, maxMessages: 3, topWordsLimit: 1, queue: queue) { result in
            _ = results.modify { $0 + [result] }
        }
        queue.sync {}
        request.dispose()
        let values = results.with { $0 }
        XCTAssertEqual(values.count, 1)
        guard case let .record(record)? = values.first else { return XCTFail("missing analytics") }
        XCTAssertEqual(record["scannedCount"], .int(2))
        XCTAssertEqual(record["totalWords"], .int(6))
        XCTAssertEqual(record["topWords"]?.asList?.count, 1)
        guard case let .record(first)? = record["topWords"]?.asList?.first else { return XCTFail("missing word") }
        XCTAssertEqual(first["word"], .string("two"))
        XCTAssertEqual(first["count"], .int(4))
    }

    func testAnalyticsSamplesPreserveSenderSnapshotsNamesAndMessageIdentifiers() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        func user(_ first: String?, _ last: String?) -> TelegramUser {
            makeUser(peer, first, last)
        }
        let first = user("Lee", "Smith")
        let authors = [first, first, user("Renamed", nil), user(nil, "Santos"), user("", "Lee"), nil, user(nil, nil), first]
        let messages = authors.enumerated().map { i, author in textEntry(1, Int32(i + 1), "Text \(i)", author: author).message }
        let samples = analyticsSamples(messages, peerId: peer)
        XCTAssertEqual(samples.map(\.authorTitle), ["Lee Smith", "Lee Smith", "Renamed", "Santos", "Lee", "Member", PeerDisplayRule.title(user(nil, nil)), "Lee Smith"])
        XCTAssertEqual(samples.map(\.authorId), authors.map { $0 == nil ? nil : "peer:0:1" })
        XCTAssertEqual(samples.map(\.peerId), Array(repeating: "peer:0:1", count: messages.count))
        XCTAssertEqual(samples.map(\.id), messages.indices.map { "message:0:1:0:\($0 + 1)" })
        XCTAssertEqual(samples.map(\.timestamp), Array(1...messages.count))
        XCTAssertEqual(samples.map(\.text), messages.map(\.text))
        XCTAssertTrue(samples.allSatisfy { $0.mediaKinds.isEmpty && !$0.hasLink })
        XCTAssertTrue(analyticsSamples([], peerId: peer).isEmpty)
    }

    func testRankedCandidatesKeepPeerSnapshotsAndFilterBeforeProjecting() {
        let first = contact(1, "First")._asPeer()
        let renamed = contact(1, "Renamed")._asPeer()
        let other = contact(2, "Other")._asPeer()
        func message(_ peer: Peer, _ time: Int32) -> Message {
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[peer.id] = peer
            return textEntry(peer.id.id._internalGetInt64Value(), time, "match").message.withUpdatedPeers(peers)
        }
        let messages = [message(first, 1), message(first, 2), message(renamed, 3), textEntry(1, 4, "match").message,
                        message(other, 5), message(first, 6), textEntry(3, 7, "hidden").message]
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { $0.id._internalGetInt64Value() != 3 }
        var page = MessagePageProjection()
        let projectHit: (Message, Value) -> Value = { page.value($0, id: $1) }
        let all = rankedSearchDocuments(messages, allowedPeers: nil, filter: "all", visibility: visibility, project: projectHit)
        XCTAssertEqual(all.map { $0.chatTitle }, ["First", "First", "Renamed", "peer:0:1", "Other", "First"])
        XCTAssertEqual(all.map { $0.peerId }, ["peer:0:1", "peer:0:1", "peer:0:1", "peer:0:1", "peer:0:2", "peer:0:1"])
        XCTAssertEqual(all.map { $0.messageValue }, messages.dropLast().map(project))
        let selected = rankedSearchDocuments(messages, allowedPeers: [first.id], filter: "all", visibility: visibility, project: projectHit)
        XCTAssertEqual(selected.map { $0.messageId }, [1, 2, 3, 4, 6].map { "message:0:1:0:\($0)" })
        XCTAssertTrue(rankedSearchDocuments(messages, allowedPeers: [], filter: "all", visibility: visibility, project: projectHit).isEmpty)
    }

    func testContactPageMatchesFullStableSortForSparseAndDeepPages() {
        let contacts = (0..<1024).map { contact(Int64(($0 * 149) % 337), "Contact \($0)") }
        let sorted = contacts.sorted { $0.id.toInt64() < $1.id.toInt64() }
        let status = EnginePeer.Presence(status: .lastWeek(isHidden: false), lastActivity: 42)
        let statuses = [sorted[30].id: status, sorted[105].id: status]
        for peers in [contacts, sorted, Array(sorted.reversed())] {
            let reference = peers.sorted { $0.id.toInt64() < $1.id.toInt64() }
            let list = EngineContactList(peers: peers, presences: statuses)
            for (offset, count) in [(0, 1), (0, 50), (30, 5), (80, 100), (300, 200), (980, 50)] {
                let end = min(peers.count, offset + count)
                let order = contactOrder(peers, through: end)
                if end <= peers.count / 4 { XCTAssertEqual(order.count, end) }
                XCTAssertEqual(order.prefix(end).map { peers[$0.index] }, Array(reference.prefix(end)))
                let items = reference[offset..<end].compactMap { peer -> Value? in
                    let value = project(peer)
                    guard value != .null else { return nil }
                    return .record(["peer": value, "presence": statuses[peer.id].map(projectPresence) ?? .null])
                }
                let expected: Value = .record(["items": .list(items), "hasEarlier": .bool(end < peers.count),
                                               "hasLater": .bool(offset > 0), "nextCursor": end < peers.count ? .string("o:\(end)") : .null])
                XCTAssertEqual(projectContactPage(list, offset: offset, count: count, withPresence: true), expected)
            }
        }
    }

    func testContactPagesUseStableNumericOrderAndRawSlotsForCursors() {
        let first = contact(2, "First")
        let second = contact(2, "Second")
        let last = contact(10, "Last")
        let presence = EnginePeer.Presence(status: .recently(isHidden: true), lastActivity: 42)
        let list = EngineContactList(peers: [last, first, contact(0, "Invalid"), second], presences: [first.id: presence])
        func row(_ peer: EnginePeer, _ status: Value = .null) -> Value { .record(["peer": project(peer), "presence": status]) }
        let status = projectPresence(presence)
        XCTAssertEqual(projectContactsWithPresence(list), .list([row(last), row(first, status), row(second, status)]))
        XCTAssertEqual(projectContactPage(list, offset: 0, count: 2, withPresence: true),
                       .record(["items": .list([row(first, status)]), "hasEarlier": true, "hasLater": false, "nextCursor": "o:2"]))
        XCTAssertEqual(projectContactPage(list, offset: 1, count: 2, withPresence: false),
                       .record(["items": .list([row(first), row(second)]), "hasEarlier": true, "hasLater": true, "nextCursor": "o:3"]))
        XCTAssertEqual(projectContactPage(list, offset: 2, count: 5, withPresence: true),
                       .record(["items": .list([row(second, status), row(last)]), "hasEarlier": false, "hasLater": true, "nextCursor": .null]))
        XCTAssertEqual(projectContactPage(list, offset: 42, count: 2, withPresence: true),
                       .record(["items": .list([]), "hasEarlier": false, "hasLater": true, "nextCursor": .null]))
        let empty = EngineContactList(peers: [], presences: [:])
        XCTAssertEqual(projectContactPage(empty, offset: 1, count: 2, withPresence: true),
                       .record(["items": .list([]), "hasEarlier": false, "hasLater": false, "nextCursor": .null]))
    }

    func testInstalledPackSearchStopsAtTwoHundredMatchesInSourceOrder() {
        var visits = 0
        let packs = (0..<500).lazy.map { i in
            visits += 1
            return StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: Int64(i)),
                                             flags: [], accessHash: 0, title: i == 0 ? "FUN" : "Cats", shortName: i % 2 == 1 ? "Fun" : "Other",
                                             thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 10)
        }
        func results(_ needle: String, expectedVisits: Int) -> [Value] {
            visits = 0
            let page = installedPacksPage(packs, matching: needle)
            XCTAssertEqual(visits, expectedVisits)
            guard case let .record(fields) = page, case let .list(items)? = fields["packs"] else {
                XCTFail("Missing installed packs")
                return []
            }
            XCTAssertEqual(fields["items"], .list([]))
            return items
        }
        let all = results("", expectedVisits: 200)
        XCTAssertEqual(all.count, 200)
        let matching = results("fun", expectedVisits: 398)
        XCTAssertEqual(matching.count, 200)
        XCTAssertEqual(matching.first, all.first)
        let last: Value = .record(["pack": project(packs[397]), "installed": .bool(true), "preview": .null])
        XCTAssertEqual(matching.last, last)
        XCTAssertEqual(results("absent", expectedVisits: 500), [])
    }

    func testLocalChannelIdsKeepRootThenArchiveOrderAndSkipHolesAndRepeats() {
        let hole = ChatListEntry.HoleEntry(ChatListHole(index: .absoluteUpperBound()))
        let root = [eventEntry(1), eventEntry(2), hole, eventEntry(1, renderedId: 8), eventEntry(3)]
        let archive = [eventEntry(4), eventEntry(5), eventEntry(3), eventEntry(4), hole]
        func ids(_ root: [ChatListEntry], _ archive: [ChatListEntry]) -> [Int64] {
            localChannelIds(root: root, archive: archive).map { $0.id._internalGetInt64Value() }
        }
        XCTAssertEqual(ids([], []), [])
        XCTAssertEqual(ids(root, []), [3, 1, 2])
        XCTAssertEqual(ids([], archive), [4, 3, 5])
        XCTAssertEqual(ids(root, archive), [3, 1, 2, 4, 5])
    }

    func testLiveChatPageStopsAtVisibleSlotsAndKeepsTheRawCursorForMissingPeers() {
        let hole = ChatListEntry.HoleEntry(ChatListHole(index: .absoluteUpperBound()))
        let missing = eventEntry(3, missing: true)
        let different = eventEntry(4, renderedId: 44)
        let newest = eventEntry(6)
        guard case let .MessageEntry(last) = missing, case let .MessageEntry(row) = different,
              case let .MessageEntry(anchor) = newest, let projected = projectChatListEntry(row),
              case let .record(fields) = projected, case let .record(peer)? = fields["peer"] else { return XCTFail("Expected chat entries") }
        XCTAssertEqual(fields["id"], .string("peer:0:44"))
        XCTAssertEqual(fields["peerId"], peer["id"])
        XCTAssertEqual(fields["cursor"], makeChatCursor(row).map { .string($0.string) })
        let entries = [eventEntry(1), eventEntry(2), missing, hole, different, eventEntry(5), newest]
        var visits: [Int64] = []
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { id in
            let number = id.id._internalGetInt64Value()
            visits.append(number)
            return number != 5
        }
        let page = liveChatListPage(entries, count: 2, anchor: anchor.index, hasEarlier: true, hasLater: false, visibility: visibility)
        XCTAssertEqual(page, .record(["items": .list([projected]), "hasEarlier": true, "hasLater": false, "isLoading": false,
                                      "nextCursor": makeChatCursor(last).map { .string($0.string) } ?? .null]))
        XCTAssertFalse(visits.contains(2))
        XCTAssertFalse(visits.contains(1))
        visits.removeAll()
        let empty = liveChatListPage(entries, count: 0, anchor: nil, hasEarlier: true, hasLater: true, visibility: visibility)
        XCTAssertEqual(empty, .record(["items": .list([]), "hasEarlier": true, "hasLater": true, "isLoading": false, "nextCursor": .null]))
        XCTAssertTrue(visits.isEmpty)
        guard let first = projectChatListEntry(anchor) else { return XCTFail("Expected the latest chat") }
        let end = liveChatListPage(entries, count: 2, anchor: nil, hasEarlier: false, hasLater: true, visibility: visibility)
        XCTAssertEqual(end, .record(["items": .list([first, projected]), "hasEarlier": false, "hasLater": true,
                                     "isLoading": false, "nextCursor": .null]))
    }

    func testChatListEventsOnlyReadVisibleIdsInPageOrder() {
        let original = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(original) }
        var titles = 0
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: { _ in
            titles += 1
            return "unused"
        }, peerDisplayLetters: original.peerDisplayLetters))
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { $0.id._internalGetInt64Value() != 6 }
        let hole = ChatListEntry.HoleEntry(ChatListHole(index: .absoluteUpperBound()))
        let mixed = [eventEntry(1), hole, eventEntry(2, missing: true), eventEntry(3, renderedId: 6),
                     eventEntry(4), eventEntry(5, renderedId: 7), eventEntry(6, renderedId: 8), eventEntry(0)]
        XCTAssertEqual(chatListEventPeerIds(mixed, visibility: visibility), ["peer:0:7", "peer:0:4", "peer:0:1"])
        let long = (1...32).map { eventEntry(Int64($0), missing: $0 == 31) }
        let expected = (2...32).reversed().filter { $0 != 6 && $0 != 31 }.map { "peer:0:\($0)" }
        XCTAssertEqual(chatListEventPeerIds(long, visibility: visibility), expected)
        XCTAssertEqual(titles, 0)
    }

    private func eventEntry(_ id: Int64, renderedId: Int64? = nil, missing: Bool = false) -> ChatListEntry {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(renderedId ?? id))
        let peer = makeUser(userId, "Alice", "Smith")
        let rendered = missing ? RenderedPeer(peerId: peerId, peers: SimpleDictionary(), associatedMedia: [:]) : RenderedPeer(peer: peer)
        let index = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7), timestamp: 800)
        return .MessageEntry(.init(index: ChatListIndex(pinningIndex: nil, messageIndex: index), messages: [], readState: nil,
                                   isRemovedFromTotalUnreadCount: false, embeddedInterfaceState: nil, renderedPeer: rendered,
                                   presence: nil, messageCounters: [:], forumTopicData: nil, topForumTopics: [], hasFailed: false,
                                   isContact: true, autoremoveTimeout: nil, storyStats: nil, extractedCachedData: nil))
    }

    func testPeerAndAuthorProjectionShareFieldsButOnlyValidAuthorsNeedInitials() {
        let hooks = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(hooks) }
        var letters: [PeerId] = []
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: hooks.peerDisplayTitle, peerDisplayLetters: { peer in
            letters.append(peer.id)
            return ["A", "B"]
        }))
        for (first, last, title) in [("Alice", "Smith", "Alice Smith"), (nil, "Smith", "Smith"), ("Alice", "", "Alice"),
                                     ("", nil, ""), ("  ", "Smith", "   Smith"), ("Éva", "王", "Éva 王")] {
            let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
            let user = makeUser(id, first, last)
            letters.removeAll()
            let peer = project(EnginePeer.user(user))
            XCTAssertEqual(peer, .record(["avatars": .list([]), "id": "peer:0:42", "kind": "user", "title": .string(title), "username": .null]))
            XCTAssertTrue(letters.isEmpty)
            for chat in [42, 100] {
                guard case let .record(message) = project(textEntry(Int64(chat), 1, "Hi", author: user)),
                      case var .record(fields) = peer else { return XCTFail("Expected records") }
                fields["initials"] = "AB"
                XCTAssertEqual(message["author"], .record(fields))
                XCTAssertEqual(message["peerId"], .string("peer:0:\(chat)"))
            }
            XCTAssertEqual(letters, [id, id])
        }
        letters.removeAll()
        guard case let .MessageEntry(data) = eventEntry(0), let invalid = data.renderedPeer.peer,
              case let .record(message) = project(textEntry(100, 1, "Hi", author: invalid)) else {
            return XCTFail("Expected a message with an invalid author")
        }
        XCTAssertEqual(message["author"], .null)
        XCTAssertTrue(letters.isEmpty)
        guard case let .record(plain) = project(textEntry(42, 1, "Plain")) else { return XCTFail("Expected plain text") }
        XCTAssertEqual(plain["author"], .null)
        XCTAssertEqual(plain["media"], .list([]))
        XCTAssertEqual(plain["webPage"], .null)
    }

    func testAvatarRepresentationsKeepTheirOrderDimensionsAndPageLimit() {
        guard case let .user(user) = contact(7, "Ada") else { return XCTFail("Expected a user") }
        let photos = (0...200).map { (index: Int) -> TelegramMediaImageRepresentation in
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: Int32(index + 1), height: Int32(index + 20)),
                                             resource: LocalFileMediaResource(fileId: Int64(index)), progressiveSizes: [],
                                             immediateThumbnailData: nil, hasVideo: false)
        }
        guard case let .record(peer) = project(EnginePeer.user(user.withUpdatedPhoto(photos))),
              case let .list(avatars)? = peer["avatars"] else { return XCTFail("Missing avatars") }
        XCTAssertEqual(avatars.count, 200)
        var shapes = Set<ObjectIdentifier>()
        for (index, avatar) in avatars.enumerated() {
            guard case let .record(record) = avatar else { return XCTFail("Expected an avatar") }
            shapes.insert(ObjectIdentifier(record.shape))
            XCTAssertEqual(record.keys, ["height", "resourceId", "width"])
            XCTAssertEqual(record.values, [.int(index + 20), .string(photos[index].resource.id.stringRepresentation), .int(index + 1)])
        }
        XCTAssertEqual(shapes.count, 1)
    }

    func testSearchAndHistoryReuseAuthorSnapshotsOnlyWithinOnePage() {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let photo = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 36, height: 36),
                                                     resource: LocalFileMediaResource(fileId: 7), progressiveSizes: [],
                                                     immediateThumbnailData: nil, hasVideo: false)
        func user(_ name: String, photo: [TelegramMediaImageRepresentation]) -> TelegramUser {
            makeUser(id, name, nil, photo: photo)
        }
        let first = user("Alice", photo: [])
        let next = user("Bob", photo: [photo])
        let entries = [textEntry(7, 1, "first", author: first), textEntry(8, 2, "second", author: next),
                       textEntry(8, 3, "third", author: first), textEntry(9, 4, "anonymous"),
                       textEntry(8, 5, "last", author: next)]
        let hooks = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(hooks) }
        var calls = 0
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: hooks.peerDisplayTitle, peerDisplayLetters: { peer in
            calls += 1
            return peer === first ? ["A"] : ["B"]
        }))
        let search = SearchMessagesResult(messages: entries.map(\.message), readStates: [:], threadInfo: [:], totalCount: 10, completed: false)
        let view = MessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
        let expectedSearch = entries.map { project($0.message) }
        let expectedHistory = entries.reversed().map(project)
        func author(_ row: Value) -> LoomRecord {
            guard case let .record(record) = row, case let .record(author)? = record["author"] else {
                XCTFail("Missing author")
                return LoomRecord()
            }
            return author
        }
        for _ in 0..<2 {
            calls = 0
            guard case let .record(result) = project(search), case let .list(messages)? = result["messages"],
                  messages.count == entries.count else { return XCTFail("Missing search results") }
            XCTAssertEqual(messages, expectedSearch)
            XCTAssertEqual(calls, 2)
            XCTAssertEqual(author(messages[0])["avatars"], .list([]))
            XCTAssertEqual(author(messages[4])["avatars"], .list([project(photo)]))
            XCTAssertTrue(author(messages[0]).sameStorage(as: author(messages[2])))
            XCTAssertTrue(author(messages[1]).sameStorage(as: author(messages[4])))
            calls = 0
            let loaded = GetMessagesResult.result(entries.map(\.message))
            XCTAssertEqual(project(loaded), .record(["status": .string("ready"), "messages": .list(expectedSearch)]))
            XCTAssertEqual(calls, 2)
            calls = 0
            guard case let .record(page) = projectHistoryPage(view, count: 5, cutoff: nil, isVisible: { _ in true }) else {
                return XCTFail("Missing history page")
            }
            XCTAssertEqual(page["items"], .list(expectedHistory))
            XCTAssertEqual(calls, 2)
            calls = 0
            XCTAssertEqual(recentTextPage([entries], count: 5, visibility: Self.visible), .list(expectedHistory))
            XCTAssertEqual(calls, 2)
            calls = 0
            let unread = projectUnreadPage(entries.map(\.message), count: 4, hasLater: true)
            XCTAssertEqual(unread, .record([
                "items": .list(Array(expectedSearch.prefix(4))), "hasEarlier": true, "hasLater": true,
                "nextCursor": makeMessageCursor(entries[3]).map { .string($0.string) } ?? .null
            ]))
            XCTAssertEqual(calls, 2)
        }
    }

    func testUnreadPageOmitsInvalidRowsButUsesTheRawBoundaryForItsCursor() {
        let first = textEntry(7, 3, "first").message
        let invalid = textEntry(0, 2, "invalid").message
        let last = textEntry(7, 1, "last").message
        let batch = [first, invalid, last]
        XCTAssertEqual(projectUnreadPage(batch, count: 2, hasLater: false), .record([
            "items": .list([project(first)]), "hasEarlier": true, "hasLater": false, "nextCursor": .null
        ]))
        XCTAssertEqual(projectUnreadPage(batch, count: 3, hasLater: true), .record([
            "items": .list([project(first), project(last)]), "hasEarlier": false, "hasLater": true, "nextCursor": .null
        ]))
    }

    func testSearchPageCapsInputsBeforeOmittingInvalidMessageIds() {
        let valid = textEntry(7, 1, "first").message
        let messages = Array(repeating: valid, count: 199) + [textEntry(0, 2, "invalid").message, textEntry(7, 3, "outside").message]
        let result = SearchMessagesResult(messages: messages, readStates: [:], threadInfo: [:], totalCount: 205, completed: false)
        guard case let .record(page) = project(result) else { return XCTFail("Missing search results") }
        XCTAssertEqual(page["messages"], .list(Array(repeating: project(valid), count: 199)))
        XCTAssertEqual(project(GetMessagesResult.progress), .record(["status": .string("loading"), "messages": .list([])]))
        XCTAssertEqual(project(GetMessagesResult.result(messages)), .record(["status": .string("ready"), "messages": .list(Array(repeating: project(valid), count: 199))]))
        XCTAssertEqual(page["totalCount"], .int(205))
        XCTAssertEqual(page["isComplete"], .bool(false))
    }

    func testHistoryRangesAndWindowsReadOnlyTheirSelectedRows() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let author = makeUser(peer, "Kim", nil)
        let entries = (1...9).map { textEntry(7, Int32($0), String($0), author: author) }
        let base = MessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
        let state = CombinedPeerReadState(states: [
            (Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 0, maxKnownId: 9, count: 4, markedUnread: false))
        ])
        let view = MessageHistoryView(base: base, fixed: nil, transient: .peer([peer: state]))
        let hooks = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(hooks) }
        var calls = 0
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: hooks.peerDisplayTitle, peerDisplayLetters: { _ in
            calls += 1
            return ["K"]
        }))
        let expected = entries.enumerated().map { index, entry in index < 5 ? project(entry) : project(entry.message) }
        for count in [0, 2, 5, 9, 12] {
            let latest = latestReadEntries(view, count: count)
            let selected = entries.suffix(count).reversed()
            XCTAssertEqual(latest.map(\.index), selected.map(\.index))
            XCTAssertEqual(latest.map(\.isRead), selected.map { $0.message.timestamp <= 5 })
            XCTAssertEqual(historyWindowEntries(view, count: count).map(\.index), selected.map(\.index))
            XCTAssertEqual(latestReadEntries(base, count: count).map(\.isRead), selected.map(\.isRead))
            calls = 0
            let window = projectHistoryWindow(view, count: count)
            XCTAssertEqual(window.items, Array(expected.reversed().prefix(count)))
            XCTAssertNil(window.earlierCursor)
            XCTAssertNil(window.laterCursor)
            XCTAssertEqual(calls, count == 0 ? 0 : 1)
            for cutoff in [nil, entries[6].index] {
                let indices = (2...7).reversed().filter { i in cutoff.map { entries[i].index < $0 } ?? true }
                let kept = indices.prefix(count)
                let more = kept.count < indices.count
                let cursor = more ? kept.last.flatMap { makeMessageCursor(entries[$0]) } : nil
                calls = 0
                let page = projectHistoryRange(view, from: 3, to: 8, count: count, upperCutoff: cutoff)
                XCTAssertEqual(page, .record([
                    "items": .list(kept.map { expected[$0] }), "from": 3, "to": 8,
                    "hasEarlier": .bool(more), "hasLater": false, "nextCursor": cursor.map { .string($0.string) } ?? .null
                ]))
                XCTAssertEqual(calls, count == 0 ? 0 : 1)
            }
        }
    }

    func testHistoryPageOnlyChecksVisibleCandidatesThroughTheFirstExtraMatch() {
        let entries = (1...9).map { textEntry(7, Int32($0), String($0)) }
        let base = MessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
        let peer = entries[0].message.id.peerId
        func state(_ read: Int32) -> MessageHistoryViewReadState {
            .peer([peer: CombinedPeerReadState(states: [
                (Namespaces.Message.Cloud, .idBased(maxIncomingReadId: read, maxOutgoingReadId: 0, maxKnownId: 9, count: 9 - read, markedUnread: false))
            ])])
        }
        let view = MessageHistoryView(base: base, fixed: state(9), transient: state(5))
        var visits: [Int32] = []
        let page = projectHistoryPage(view, count: 2, cutoff: entries[7].index) { message in
            visits.append(message.timestamp)
            return !message.timestamp.isMultiple(of: 2)
        }
        XCTAssertEqual(page, .record([
            "items": .list([project(entries[6].message), project(entries[4])]),
            "hasEarlier": true, "hasLater": false, "nextCursor": makeMessageCursor(entries[4]).map { .string($0.string) } ?? .null
        ]))
        XCTAssertEqual(visits, [7, 6, 5, 4, 3])
        let end = projectHistoryPage(view, count: 2, cutoff: entries[2].index) { _ in true }
        XCTAssertEqual(end, .record([
            "items": .list([project(entries[1]), project(entries[0])]), "hasEarlier": false, "hasLater": false, "nextCursor": .null
        ]))
        let empty = projectHistoryPage(view, count: 0, cutoff: nil) { _ in true }
        XCTAssertEqual(empty, .record(["items": .list([]), "hasEarlier": true, "hasLater": false, "nextCursor": .null]))
        let invalid = MessageHistoryView(tag: nil, namespaces: .all, entries: [entries[0], textEntry(0, 2, "")],
                                         holeEarlier: false, holeLater: false, isLoading: false)
        let first = projectHistoryPage(invalid, count: 1, cutoff: nil) { _ in true }
        XCTAssertEqual(first, .record(["items": .list([.null]), "hasEarlier": true, "hasLater": false, "nextCursor": .null]))
    }

    func testHistoryProjectionUsesHostInitialsAndPreservesReadState() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let author = makeUser(peerId, nil, nil)
        let entry = textEntry(42, 100, "Hello", messageId: 7, author: author)
        let original = LoomTelegramReadHooks.current
        defer { LoomTelegramReadHooks.install(original) }
        LoomTelegramReadHooks.install(.init(peerDisplayTitle: original.peerDisplayTitle, peerDisplayLetters: { peer in
            XCTAssertEqual(peer.id, peerId)
            return ["D"]
        }))

        guard case let .record(history) = project(entry),
              case let .record(event) = project(entry.message),
              case let .record(authorRecord)? = history["author"] else { return XCTFail("Expected Telegram message and author records") }
        XCTAssertEqual(history["id"], .string("message:0:42:0:7"))
        XCTAssertEqual(history["text"], .string("Hello"))
        XCTAssertEqual(authorRecord["initials"], .string("D"))
        XCTAssertEqual(history["isRead"], .bool(true))
        XCTAssertEqual(event["isRead"], .bool(false))
        XCTAssertEqual(history["author"], event["author"])
    }

    func testGeneratedProjectionKeepsOptionalFieldsAndStringIdentifiers() {
        let call = EngineGroupCallDescription(id: 9_007_199_254_740_993, accessHash: 0, title: nil, scheduleTimestamp: 42, subscribedToScheduled: true, isStream: nil)
        XCTAssertEqual(project(call), .record([
            "id": .string("9007199254740993"), "title": .null, "scheduledAt": .int(42), "subscribed": .bool(true), "isStream": .null,
        ]))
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

    func testStoryMediaGridDeduplicatesAndSendsRawItems() throws {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(101))
        let peer = PeerReference.user(id: 101, accessHash: 12345)
        func first() -> StoryListContextState.Item { makeVideoStoryItem(peerId: peerId, id: 1, duration: 15, timestamp: 1_700_000_000) }
        let item1 = first()
        let item2 = makeVideoStoryItem(peerId: peerId, id: 2, duration: 3665, timestamp: 1_700_000_060)

        let items = LoomAppDataAccountBackend.storyItems([item1, item2, first()], album: peer, grid: (peerId, [2])) { rows in
            XCTAssertEqual(rows.map { $0.1 }, [item1, item2])
            return [(true, 15, false, ""), (true, 3665, false, "")]
        }
        let tileValues = items.asList ?? []
        let revision = makeVideoStoryItem(peerId: peerId, id: 1, duration: 45, timestamp: 1_700_000_100)
        let revised = LoomAppDataAccountBackend.storyItems([item1, revision, first()], album: peer, grid: (peerId, [])) { rows in
            XCTAssertEqual(rows.map { $0.1 }, [item1, revision])
            return [(true, 15, false, ""), (true, 45, false, "")]
        }
        XCTAssertEqual(revised.asList?.map { value -> Value in
            guard case let .record(row) = value else { return .null }
            return row["seconds"] ?? .null
        }, [.int(15), .int(45)])
        XCTAssertEqual(tileValues.count, 2)
        guard case let .record(tile) = try XCTUnwrap(tileValues.last) else { return XCTFail("Expected tile") }
        let fields = ["art", "seenCount", "pinned", "own", "audience", "seconds", "timestamp"]
        XCTAssertEqual(fields.map { tile[$0] ?? .null }, [.string("storyTile:\(peerId.toInt64())_0_2"), 6, true, true, "everyone", 3665, 1_700_000_060])
    }
}
