import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerMediaPaging

final class PeerMediaPaginationTests: XCTestCase {
    private let botId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))

    private func makeResult(_ id: String) -> ChatContextResult {
        .externalReference(.init(
            queryId: 1,
            id: id,
            type: "audio",
            title: id,
            description: nil,
            url: nil,
            content: nil,
            thumbnail: nil,
            message: .auto(caption: "", entities: nil, replyMarkup: nil)
        ))
    }

    private func makeCollection(ids: [String], nextOffset: String?) -> ChatContextResultCollection {
        ChatContextResultCollection(
            botId: botId,
            peerId: botId,
            query: "track",
            geoPoint: nil,
            queryId: 1,
            nextOffset: nextOffset,
            presentation: .list,
            switchPeer: nil,
            webView: nil,
            results: ids.map(makeResult),
            cacheTimeout: 0
        )
    }

    private func requestNext(_ loadMore: ValuePipe<Void>) {
        loadMore.putNext(())
        drainMainQueue()
    }

    private func drainMainQueue() {
        let done = expectation(description: "drain")
        DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 5)
    }

    func testBotPaginationDeduplicatesResultsAcrossPagesAndStopsAtEmptyOffset() {
        checkBotPagination(first: ["a", "b"], second: ["b", "c"], combined: ["a", "b", "c"], nextOffset: "")
    }

    func testBotPaginationStopsOnRepeatedOffsetCycle() {
        checkBotPagination(first: ["a"], second: ["b"], combined: ["a", "b"], nextOffset: "page-2")
    }

    private func checkBotPagination(first: [String], second: [String], combined: [String], nextOffset: String) {
        let loadMore = ValuePipe<Void>()
        var requestedOffsets: [String] = []
        var emissions: [[String]] = []
        let pages = [
            "": makeCollection(ids: first, nextOffset: "page-2"),
            "page-2": makeCollection(ids: second, nextOffset: nextOffset)
        ]
        let disposable = sendAudioBotSearchResults(loadMore: loadMore.signal(), request: { offset in
            requestedOffsets.append(offset)
            return .single(pages[offset])
        }).start(next: { emissions.append($0.map(\.id)) })
        defer { disposable.dispose() }

        drainMainQueue()
        XCTAssertEqual(requestedOffsets, [""])
        XCTAssertEqual(emissions, [first])
        for _ in 0..<2 {
            requestNext(loadMore)
            XCTAssertEqual(requestedOffsets, ["", "page-2"])
            XCTAssertEqual(emissions, [first, combined])
        }
    }

    func testBotPaginationIgnoresLoadMoreWhileInFlightAndRetriesAfterNilOrEmptyCompletion() {
        let loadMore = ValuePipe<Void>()
        var requestedOffsets: [String] = []
        var emissions: [[String]] = []
        var subscribers: [Subscriber<ChatContextResultCollection?, NoError>] = []

        let disposable = sendAudioBotSearchResults(loadMore: loadMore.signal(), request: { offset in
            requestedOffsets.append(offset)
            return Signal { subscriber in
                subscribers.append(subscriber)
                return EmptyDisposable
            }
        }).start(next: { emissions.append($0.map(\.id)) })
        defer { disposable.dispose() }

        drainMainQueue()
        XCTAssertEqual(requestedOffsets, [""])
        XCTAssertEqual(emissions, [])

        requestNext(loadMore)
        XCTAssertEqual(requestedOffsets, [""])

        subscribers[0].putNext(nil)
        subscribers[0].putCompletion()
        drainMainQueue()
        XCTAssertEqual(emissions, [[]])

        requestNext(loadMore)
        XCTAssertEqual(requestedOffsets, ["", ""])

        subscribers[1].putCompletion()
        drainMainQueue()
        XCTAssertEqual(emissions, [[], []])

        requestNext(loadMore)
        XCTAssertEqual(requestedOffsets, ["", "", ""])

        subscribers[2].putNext(makeCollection(ids: ["final"], nextOffset: nil))
        subscribers[2].putCompletion()
        drainMainQueue()
        XCTAssertEqual(emissions, [[], [], ["final"]])

        requestNext(loadMore)
        XCTAssertEqual(requestedOffsets, ["", "", ""])
    }

    func testBotPaginationTakesFirstValueAndDisposesInFlightRequest() {
        let loadMore = ValuePipe<Void>()
        var emissions: [[String]] = []
        var secondSubscriber: Subscriber<ChatContextResultCollection?, NoError>?
        var secondDisposed = false

        let disposable = sendAudioBotSearchResults(loadMore: loadMore.signal(), request: { offset in
            if offset.isEmpty {
                return Signal { subscriber in
                    subscriber.putNext(self.makeCollection(ids: ["first"], nextOffset: "p2"))
                    subscriber.putNext(self.makeCollection(ids: ["ignored"], nextOffset: "p3"))
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
            }
            return Signal { subscriber in
                secondSubscriber = subscriber
                return ActionDisposable {
                    secondDisposed = true
                }
            }
        }).start(next: { emissions.append($0.map(\.id)) })

        drainMainQueue()
        XCTAssertEqual(emissions, [["first"]])

        requestNext(loadMore)
        XCTAssertNotNil(secondSubscriber)
        XCTAssertFalse(secondDisposed)

        disposable.dispose()
        XCTAssertTrue(secondDisposed)

        secondSubscriber?.putNext(makeCollection(ids: ["late"], nextOffset: nil))
        secondSubscriber?.putCompletion()
        drainMainQueue()
        XCTAssertEqual(emissions, [["first"]])
    }

    func testSearchPaginationEmitsInitialNilHandlesInFlightEmptyCompletionAndDisposal() {
        let loadMore = ValuePipe<Void>()
        var requestCount = 0
        var receivedNilStateCount = 0
        var emissions: [[Message]?] = []
        var subscribers: [Subscriber<(SearchMessagesResult, SearchMessagesState), NoError>] = []
        var disposedFlags: [Bool] = []

        let disposable = peerMediaSearchMessages(loadMore: loadMore.signal(), request: { state in
            requestCount += 1
            if state == nil {
                receivedNilStateCount += 1
            }
            let index = disposedFlags.count
            disposedFlags.append(false)
            return Signal { subscriber in
                subscribers.append(subscriber)
                return ActionDisposable {
                    disposedFlags[index] = true
                }
            }
        }).start(next: { messages in
            emissions.append(messages)
        })

        drainMainQueue()
        XCTAssertEqual(requestCount, 1)
        XCTAssertEqual(receivedNilStateCount, 1)
        XCTAssertEqual(emissions.count, 1)
        XCTAssertNil(emissions[0])

        requestNext(loadMore)
        XCTAssertEqual(requestCount, 1)

        subscribers[0].putCompletion()
        drainMainQueue()
        XCTAssertEqual(emissions.count, 2)
        XCTAssertEqual(emissions[1]?.count, 0)

        requestNext(loadMore)
        XCTAssertEqual(requestCount, 2)
        XCTAssertFalse(disposedFlags[1])

        disposable.dispose()
        XCTAssertTrue(disposedFlags[1])
    }

    func testClearingSearchDisposesPendingPageAndRejectsItsLateResult() {
        let query = ValuePipe<String>()
        let more = ValuePipe<Void>()
        var requests: [Subscriber<String, NoError>] = []
        var cancelled = false
        var updates: [String] = []
        let pages = query.signal() |> mapToSignal { text -> Signal<String, NoError> in
            guard !text.isEmpty else { return .single("history") }
            return peerMediaPaginate(loadMore: more.signal(), initialState: "", currentOutput: { $0 }, request: { cursor in
                Signal { subscriber in
                    requests.append(subscriber)
                    return ActionDisposable { if cursor == "first" { cancelled = true } }
                }
            }, apply: { cursor, page in cursor = page; return false })
        }
        let disposable = pages.start(next: { updates.append($0) })
        defer { disposable.dispose() }
        query.putNext("snow")
        drainMainQueue()
        requests.first?.putNext("first")
        drainMainQueue()
        requestNext(more)
        XCTAssertEqual(requests.count, 2)
        XCTAssertFalse(cancelled)
        query.putNext("")
        requests.last?.putNext("late")
        requestNext(more)
        XCTAssertTrue(cancelled)
        XCTAssertEqual(requests.count, 2)
        query.putNext("rain")
        drainMainQueue()
        requests[1].putNext("late")
        requests[2].putNext("found")
        drainMainQueue()
        XCTAssertEqual(updates, ["first", "history", "found"])
    }

    func testGenericPaginationThreadsCursorAndStopsWhenCompleted() {
        struct PageState {
            var cursor: Int?
            var items: [String] = []
        }

        let loadMore = ValuePipe<Void>()
        var requestedCursors: [Int?] = []
        var emissions: [[String]?] = []

        let disposable = peerMediaPaginate(
            loadMore: loadMore.signal(),
            initialState: PageState(),
            initialOutput: { _ -> [String]? in nil },
            currentOutput: { $0.items },
            request: { state -> Signal<([String], Int, Bool), NoError> in
                requestedCursors.append(state.cursor)
                if state.cursor == nil {
                    return .single((["m1"], 10, false))
                }
                return .single((["m1", "m2"], 20, true))
            },
            apply: { state, page in
                state.items = page.0
                state.cursor = page.1
                return page.2
            }
        ).start(next: { emissions.append($0) })
        defer { disposable.dispose() }

        drainMainQueue()
        XCTAssertEqual(requestedCursors, [nil])
        XCTAssertEqual(emissions.count, 2)
        XCTAssertNil(emissions[0])
        XCTAssertEqual(emissions[1], ["m1"])

        requestNext(loadMore)
        XCTAssertEqual(requestedCursors, [nil, 10])
        XCTAssertEqual(emissions.count, 3)
        XCTAssertEqual(emissions[2], ["m1", "m2"])

        requestNext(loadMore)
        XCTAssertEqual(requestedCursors, [nil, 10])
    }
}
