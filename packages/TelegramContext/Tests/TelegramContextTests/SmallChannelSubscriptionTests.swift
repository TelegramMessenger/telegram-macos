import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class SmallChannelSubscriptionTests: XCTestCase {
    private final class Counters {
        var created = 0
        var released = 0
        var subscriptions = 0
        var cancellations = 0
    }

    private final class Source: SmallChannelPresenceSource {
        let counters: Counters
        var update: ((ChannelMemberListState) -> Void)?
        var send: ((Int32) -> Void)?

        init(_ counters: Counters) {
            self.counters = counters
            counters.created += 1
        }

        deinit {
            counters.released += 1
        }

        func observeRecentMembers(peerId: PeerId, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable {
            update = updated
            updated(ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: .loading(initial: true)))
            return ActionDisposable { [weak self] in
                self?.update = nil
            }
        }

        func memberPresenceCounts(for ids: Set<PeerId>) -> Signal<Int32, NoError> {
            let counters = self.counters
            return Signal { [weak self] subscriber in
                counters.subscriptions += 1
                self?.send = subscriber.putNext
                subscriber.putNext(0)
                return ActionDisposable { counters.cancellations += 1 }
            }
        }
    }

    func testClosingTheOwnerReleasesEveryActivePresenceView() {
        Queue.mainQueue().sync {
            let counters = Counters()
            var subscriptions: [Disposable] = []
            weak var last: Source?
            for _ in 0..<100 {
                autoreleasepool {
                    let source = Source(counters)
                    last = source
                    subscriptions.append(source.observeSmallChannelCounts(peerId: PeerId(10)).start())
                }
            }
            XCTAssertNil(last)
            XCTAssertEqual(counters.created, 100)
            XCTAssertEqual(counters.released, counters.created)
            XCTAssertEqual(counters.subscriptions, 100)
            XCTAssertEqual(counters.cancellations, 100)
            subscriptions.forEach { $0.dispose() }
            XCTAssertEqual(counters.cancellations, 100)
        }
    }

    func testActivePresenceViewAllocationAndDisposal() {
        Queue.mainQueue().sync {
            let counters = Counters()
            let id = PeerId(10)
            let sources = (0..<128).map { _ in Source(counters) }
            func measure() -> Int {
                #if os(macOS)
                var before = malloc_statistics_t()
                var active = malloc_statistics_t()
                malloc_zone_statistics(nil, &before)
                #endif
                let readers = sources.map { $0.observeSmallChannelCounts(peerId: id).start() }
                #if os(macOS)
                malloc_zone_statistics(nil, &active)
                #endif
                readers.forEach { $0.dispose() }
                sources.forEach { $0.send = nil }
                #if os(macOS)
                return Int(active.blocks_in_use) - Int(before.blocks_in_use)
                #else
                return 0
                #endif
            }
            let samples = [measure(), measure(), measure()]
            XCTAssertEqual(counters.subscriptions, sources.count * samples.count)
            XCTAssertEqual(counters.cancellations, counters.subscriptions)
            #if os(macOS)
            XCTAssertLessThan(samples.sorted()[1], sources.count * 27)
            #endif
        }
    }

    private func singleMemberState() -> ChannelMemberListState {
        let id = PeerId(1)
        let user = TelegramUser(id: id, accessHash: nil, firstName: "Test", lastName: nil, username: nil,
                                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let member = RenderedChannelParticipant(participant: .member(id: id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .user(user))
        return ChannelMemberListState(list: [member], peerStoryStats: [:], loadingState: .ready(hasMore: false))
    }

    func testMemberChangeInsideFirstCountKeepsTheNewView() {
        Queue.mainQueue().sync {
            let counters = Counters()
            let source = Source(counters)
            let state = singleMemberState()
            var values: [[Int32]] = []
            var stale: ((Int32) -> Void)?
            let token = source.observeSmallChannelCounts(peerId: PeerId(10)).start(next: { total, recent in
                values.append([total, recent])
                if values.count == 1 {
                    stale = source.send
                    source.update?(state)
                    stale?(42)
                }
            })
            XCTAssertEqual(counters.subscriptions, 2)
            XCTAssertEqual(counters.cancellations, 1)
            source.send?(1)
            stale?(43)
            source.update?(state)
            source.send?(0)
            token.dispose()
            XCTAssertEqual(values, [[0, 0], [1, 0], [1, 1], [1, 0]])
            XCTAssertEqual(counters.cancellations, 2)
        }
    }

    func testQueuedBackgroundCountBelongsToTheOriginalList() {
        let delivered = expectation(description: "Latest online count")
        let source = Source(Counters())
        var values: [[Int32]] = []
        var token: Disposable?
        Queue.mainQueue().sync {
            token = source.observeSmallChannelCounts(peerId: PeerId(10)).start(next: { total, recent in
                XCTAssertTrue(Thread.isMainThread)
                values.append([total, recent])
                if recent == 1 { delivered.fulfill() }
            })
            let stale = source.send
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                stale?(42)
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            source.update?(singleMemberState())
            let current = source.send
            DispatchQueue.global().async {
                current?(1)
            }
        }
        wait(for: [delivered], timeout: 2)
        withExtendedLifetime(source) {
            Queue.mainQueue().sync {
                token?.dispose()
                XCTAssertEqual(values, [[0, 0], [1, 0], [1, 1]])
            }
        }
    }

    func testIdChangesReplaceTheViewAndExplicitDisposalStopsDelivery() {
        Queue.mainQueue().sync {
            let counters = Counters()
            let source = Source(counters)
            var values: [[Int32]] = []
            let token = source.observeSmallChannelCounts(peerId: PeerId(10)).start(next: { total, recent in
                XCTAssertTrue(Thread.isMainThread)
                values.append([total, recent])
            })
            let stale = source.send
            let state = singleMemberState()
            source.update?(state)
            stale?(42)
            source.send?(1)
            source.update?(state)
            source.send?(1)
            XCTAssertEqual(counters.subscriptions, 2)
            XCTAssertEqual(counters.cancellations, 1)
            token.dispose()
            source.send?(0)
            XCTAssertEqual(counters.cancellations, 2)
            XCTAssertEqual(values, [[0, 0], [1, 0], [1, 1]])
        }
    }
}
