import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class MemberListPagingTests: XCTestCase {
    private final class Pages: ChannelMemberListPaging {
        var states: [ChannelMemberListLoadingState] = []
        var onReady: (() -> Void)?
        var immediate: [RenderedChannelParticipant]?
        var listStateValue = ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: .ready(hasMore: true)) {
            didSet {
                states.append(listStateValue.loadingState)
                if case .ready(hasMore: true) = listStateValue.loadingState {
                    onReady?()
                }
            }
        }
        var loadingDisposable: Disposable?
        var pageRevision = 0
        var offsets: [Int] = []
        var cancelled: [Int] = []
        var replies: [([RenderedChannelParticipant]) -> Void] = []

        func loadMoreSignal(count: Int32) -> Signal<[RenderedChannelParticipant], NoError> {
            let offset = listStateValue.list.count
            return Signal { [weak self] subscriber in
                self?.offsets.append(offset)
                self?.replies.append { members in
                    subscriber.putNext(members)
                    subscriber.putCompletion()
                }
                if let immediate = self?.immediate {
                    self?.immediate = nil
                    subscriber.putNext(immediate)
                    subscriber.putCompletion()
                }
                return ActionDisposable { [weak self] in
                    self?.cancelled.append(offset)
                }
            }
        }

        func checkUpdateHead() {}

        deinit {
            loadingDisposable?.dispose()
        }
    }

    private func member(_ number: Int64) -> RenderedChannelParticipant {
        let id = EnginePeer.Id(number)
        let user = TelegramUser(id: id, accessHash: nil, firstName: "Test", lastName: nil, username: nil,
                                phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let participant = ChannelParticipant.member(id: id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil)
        return RenderedChannelParticipant(participant: participant, peer: .user(user))
    }

    func testMemberIdsTrackTheCurrentPageIncludingOverlaps() {
        var state = ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: .loading(initial: true))
        XCTAssertTrue(state.memberIds.isEmpty)
        state.list = (1...64).map { member(Int64($0)) }
        state.list.append(contentsOf: [member(1), member(64), member(65)])
        XCTAssertEqual(state.memberIds, Set((1...65).map { EnginePeer.Id(Int64($0)) }))
        state.list = [member(65), member(65)]
        XCTAssertEqual(state.memberIds, [EnginePeer.Id(65)])
        state.list.removeAll()
        XCTAssertTrue(state.memberIds.isEmpty)
    }

    func testCombinedCategoriesKeepFirstMembersAndLatestStoryStats() {
        let first = EnginePeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
        let latest = EnginePeerStoryStats(totalCount: 3, unseenCount: 2, hasUnseenCloseFriends: true, hasLiveItems: false)
        let restricted = ChannelMemberListState(list: [member(2), member(1), member(2)], peerStoryStats: [EnginePeer.Id(1): first, EnginePeer.Id(2): first], loadingState: .ready(hasMore: false))
        let banned = ChannelMemberListState(list: [member(1), member(3), member(3)], peerStoryStats: [EnginePeer.Id(1): latest, EnginePeer.Id(3): latest], loadingState: .ready(hasMore: true))
        let combined = ChannelMemberListState.combined([restricted, banned])
        XCTAssertEqual(combined.list.map(\.peer.id), [EnginePeer.Id(2), EnginePeer.Id(1), EnginePeer.Id(3)])
        XCTAssertEqual(combined.peerStoryStats, [EnginePeer.Id(2): first, EnginePeer.Id(1): latest, EnginePeer.Id(3): latest])
        XCTAssertEqual(combined.loadingState, .ready(hasMore: true))
        XCTAssertEqual(restricted.list.count, 3)
        XCTAssertEqual(restricted.peerStoryStats[EnginePeer.Id(1)], first)
        let empty = ChannelMemberListState.combined([])
        XCTAssertEqual(empty.loadingState, .ready(hasMore: false))
        XCTAssertEqual(ChannelMemberListState.combined([empty, banned]).list.map(\.peer.id), [EnginePeer.Id(1), EnginePeer.Id(3)])
    }

    func testCombinedCategoriesWaitForInitialDataAndStopAtTheFirstPendingPage() {
        let stats = EnginePeerStoryStats(totalCount: 4, unseenCount: 0, hasUnseenCloseFriends: false, hasLiveItems: true)
        let waiting = ChannelMemberListState(list: [], peerStoryStats: [EnginePeer.Id(3): stats], loadingState: .loading(initial: true))
        let next = ChannelMemberListState(list: [member(2), member(1)], peerStoryStats: [EnginePeer.Id(2): stats], loadingState: .ready(hasMore: false))
        for state in [ChannelMemberListLoadingState.ready(hasMore: true), .loading(initial: false), .loading(initial: true)] {
            let current = ChannelMemberListState(list: [member(1)], peerStoryStats: [:], loadingState: state)
            let pending = ChannelMemberListState.combined([current, waiting])
            XCTAssertTrue(pending.list.isEmpty)
            XCTAssertTrue(pending.peerStoryStats.isEmpty)
            XCTAssertEqual(pending.loadingState, .loading(initial: true))
            let visible = ChannelMemberListState.combined([current, next])
            XCTAssertEqual(visible.list.map(\.peer.id), [EnginePeer.Id(1)])
            XCTAssertTrue(visible.peerStoryStats.isEmpty)
            XCTAssertEqual(visible.loadingState, state)
            let both = ChannelMemberListState.combined([next, current])
            XCTAssertEqual(both.list.map(\.peer.id), [EnginePeer.Id(2), EnginePeer.Id(1)])
            XCTAssertEqual(both.peerStoryStats, next.peerStoryStats)
            XCTAssertEqual(both.loadingState, state)
        }
    }

    func testQueuedPageCannotReplaceARefreshOrKeepAClosedListAlive() {
        let drained = expectation(description: "Page replies delivered")
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.loadMore()
            func enqueue(_ pages: Pages, memberId: Int64) {
                let reply = pages.replies.last!
                let incoming = member(memberId)
                let sent = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    reply([incoming])
                    sent.signal()
                }
                XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            }
            enqueue(pages, memberId: 99)
            pages.updateHeadMembers([member(1)])
            enqueue(pages, memberId: 2)
            weak var released: Pages?
            autoreleasepool {
                let temporary = Pages()
                released = temporary
                temporary.loadMore()
                enqueue(temporary, memberId: 3)
            }
            XCTAssertNil(released)
            DispatchQueue.main.async {
                XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), [EnginePeer.Id(1), EnginePeer.Id(2)])
                XCTAssertEqual(pages.states, [.loading(initial: false), .loading(initial: false), .ready(hasMore: false)])
                drained.fulfill()
            }
        }
        wait(for: [drained], timeout: 3)
    }

    func testImmediatePageDoesNotCancelTheNextRequestStartedByItsReader() {
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.immediate = (1...64).map { member(Int64($0)) }
            pages.onReady = { [weak pages] in pages?.loadMore() }
            pages.loadMore()
            XCTAssertEqual(pages.offsets, [0, 64])
            XCTAssertFalse(pages.cancelled.contains(64))
            pages.replies.last?([member(65)])
            XCTAssertEqual(pages.listStateValue.list.last?.peer.id, EnginePeer.Id(65))
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
        }
    }

    func testIdleHeadRefreshDoesNotRestartAPageStartedByItsReader() {
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.listStateValue.list = [member(1)]
            pages.onReady = { [weak pages] in pages?.loadMore() }
            pages.updateHeadMembers([member(2)])
            XCTAssertEqual(pages.offsets, [2])
            XCTAssertTrue(pages.cancelled.isEmpty)
            pages.replies.first?([member(3)])
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), [EnginePeer.Id(2), EnginePeer.Id(1), EnginePeer.Id(3)])
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
        }
    }

    func testHeadRefreshResumesThePendingPageFromTheMergedOffset() {
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.listStateValue.list = [member(1), member(2)]
            pages.states.removeAll()
            pages.loadMore()
            pages.updateHeadMembers([member(3), member(1)])
            pages.loadMore()
            XCTAssertEqual(pages.offsets, [2, 3])
            XCTAssertEqual(pages.cancelled, [2])
            XCTAssertEqual(pages.states, [.loading(initial: false), .loading(initial: false)])
            pages.replies[0]([member(10)])
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), [EnginePeer.Id(3), EnginePeer.Id(1), EnginePeer.Id(2)])
            pages.replies.last?([member(2), member(4)])
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), [EnginePeer.Id(3), EnginePeer.Id(1), EnginePeer.Id(2), EnginePeer.Id(4)])
            pages.loadMore()
            XCTAssertEqual(pages.offsets.count, 2)
        }
    }

    func testUnchangedHeadKeepsThePageAndIdleRefreshDoesNotStartAnother() {
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.listStateValue.list = [member(1)]
            pages.loadMore()
            pages.updateHeadMembers(nil)
            XCTAssertEqual(pages.offsets, [1])
            XCTAssertTrue(pages.cancelled.isEmpty)
            pages.replies[0]([member(2)])
            pages.updateHeadMembers([member(3)])
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), [EnginePeer.Id(3), EnginePeer.Id(1), EnginePeer.Id(2)])
            XCTAssertEqual(pages.offsets, [1])
        }
    }

    func testMergesKeepOrderAndOnlyExcludeIdsFromTheLeadingBatch() {
        Queue.mainQueue().sync {
            for count in [0, 1, 4, 64, 256] {
                let pages = Pages()
                let previous = (1...256).prefix(count).map { member(Int64($0)) }
                let incoming = [member(1), member(300), member(300), member(5)]
                let expected = previous + incoming.filter { next in
                    !previous.contains { $0.peer.id == next.peer.id }
                }
                pages.listStateValue.list = previous
                pages.loadMore()
                pages.replies[0](incoming)
                XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), expected.map(\.peer.id))
                XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
                pages.updateHeadMembers(incoming)
                let refreshed = incoming + previous.filter { existing in
                    !incoming.contains { $0.peer.id == existing.peer.id }
                }
                XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), refreshed.map(\.peer.id))
            }
        }
    }

    func testInterleavedPageAndHeadKeepOrderAndRepeatedNewMembers() {
        Queue.mainQueue().sync {
            let members = (1...160).map { member(Int64($0)) }
            let even = members.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }
            for count in [1, 2, 63, 64, 65, 128, 160] {
                let incoming = Array(members.prefix(count)) + [members[1], members[1], members[0]]
                let expected = even + incoming.filter { next in !even.contains { $0.peer.id == next.peer.id } }
                let pages = Pages()
                pages.listStateValue.list = even
                pages.loadMore()
                pages.replies[0](incoming)
                XCTAssertEqual(pages.listStateValue.list, expected)
                pages.listStateValue.list = incoming
                pages.updateHeadMembers(even)
                XCTAssertEqual(pages.listStateValue.list, expected)
            }
        }
    }

    func testLastReaderResetKeepsOnlyFirstPageStorage() {
        Queue.mainQueue().sync {
            let pages = Pages()
            let members = (1...4096).map { member(Int64($0)) }
            let first = Array(members.prefix(64))
            let stats = EnginePeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)
            pages.listStateValue = ChannelMemberListState(list: members, peerStoryStats: [EnginePeer.Id(1): stats], loadingState: .ready(hasMore: false))
            pages.reset(false)
            XCTAssertEqual(pages.listStateValue.list, first)
            XCTAssertLessThanOrEqual(pages.listStateValue.list.capacity, first.capacity * 2)
            XCTAssertEqual(pages.listStateValue.peerStoryStats, [EnginePeer.Id(1): stats])
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: true))
            XCTAssertEqual(members.count, 4096)
            pages.loadMore()
            XCTAssertEqual(pages.offsets, [64])
        }
    }

    func testResetPreservesFirstLoadAndForcedResetKeepsTheFullOffset() {
        Queue.mainQueue().sync {
            let pages = Pages()
            pages.loadMore()
            pages.reset(false)
            pages.reset(true)
            XCTAssertTrue(pages.cancelled.isEmpty)
            let members = (1...128).map { member(Int64($0)) }
            pages.replies[0](members)
            pages.loadMore()
            pages.reset(true)
            XCTAssertEqual(pages.cancelled, [0, 128])
            XCTAssertEqual(pages.listStateValue.list, members)
            pages.loadMore()
            XCTAssertEqual(pages.offsets, [0, 128, 128])
            pages.reset(false)
            XCTAssertEqual(pages.cancelled, [0, 128, 128])
            pages.replies[2]([member(129)])
            XCTAssertEqual(pages.listStateValue.list, Array(members.prefix(64)))
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: true))
        }
    }

    func testPageSizeBeforeOverlapDeterminesWhetherToContinue() {
        Queue.mainQueue().sync {
            let pages = Pages()
            let first = (1...64).map { member(Int64($0)) }
            pages.loadMore()
            pages.replies[0](first)
            pages.loadMore()
            pages.replies[1](first)
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), first.map(\.peer.id))
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: true))
            pages.loadMore()
            pages.replies[2]([])
            XCTAssertEqual(pages.listStateValue.list.map(\.peer.id), first.map(\.peer.id))
            XCTAssertEqual(pages.listStateValue.loadingState, .ready(hasMore: false))
            XCTAssertEqual(pages.offsets, [0, 64, 64])
        }
    }
}
