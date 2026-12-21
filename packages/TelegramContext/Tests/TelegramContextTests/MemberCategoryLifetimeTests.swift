import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class MemberCategoryLifetimeTests: XCTestCase {
    private final class MemberList: ChannelMemberCategoryListContext {
        let updates = ValuePipe<ChannelMemberListState>()
        var listState: Signal<ChannelMemberListState, NoError> { updates.signal() }
        let released: XCTestExpectation

        init(_ released: XCTestExpectation) {
            self.released = released
        }

        func loadMore() {}
        func reset(_ force: Bool) {}
        func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {}
        func forceUpdateHead() {}

        func send(_ state: ChannelMemberListLoadingState) {
            updates.putNext(ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: state))
        }

        deinit {
            released.fulfill()
        }
    }

    func testNestedRefreshCannotRestoreLoadingAfterTheListIsReady() {
        let released = expectation(description: "List released")
        Queue.mainQueue().sync {
            let list = MemberList(released)
            let channel = PeerChannelMemberCategoriesContext { _ in }
            let first = channel.getContext(key: .recent, requestUpdate: false, updated: { state in
                if case .loading = state.loadingState {
                    list.send(.ready(hasMore: false))
                }
            }) { list }.0
            var seen: [ChannelMemberListLoadingState] = []
            let second = channel.getContext(key: .recent, requestUpdate: false, updated: { seen.append($0.loadingState) }) { list }.0
            list.send(.loading(initial: true))
            XCTAssertEqual(seen, [.ready(hasMore: false)])
            let third = channel.getContext(key: .recent, requestUpdate: false, updated: { seen.append($0.loadingState) }) { list }.0
            XCTAssertEqual(seen, [.ready(hasMore: false), .ready(hasMore: false)])
            first.dispose()
            second.dispose()
            third.dispose()
        }
        wait(for: [released], timeout: 2)
    }

    func testQueuedLoadingCannotOverwriteReadyStateForCurrentOrLaterReaders() {
        let released = expectation(description: "List released")
        let drained = expectation(description: "Queued loading drained")
        var channel: PeerChannelMemberCategoriesContext? = PeerChannelMemberCategoriesContext { _ in }
        var live: Disposable?
        var seen: [ChannelMemberListLoadingState] = []
        Queue.mainQueue().sync {
            let list = MemberList(released)
            live = channel!.getContext(key: .recent, requestUpdate: false, updated: { seen.append($0.loadingState) }) { list }.0
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                list.send(.loading(initial: true))
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            list.send(.ready(hasMore: true))
            XCTAssertEqual(seen, [.ready(hasMore: true)])
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 2)
        Queue.mainQueue().sync {
            let late = channel!.getContext(key: .recent, requestUpdate: false, updated: { seen.append($0.loadingState) }) { MemberList(released) }.0
            XCTAssertEqual(seen, [.ready(hasMore: true), .ready(hasMore: true)])
            live?.dispose()
            late.dispose()
            channel = nil
        }
        wait(for: [released], timeout: 2)
    }

    func testDisposalDuringDeliverySkipsTheClosedReaderAndKeepsTheNextOne() {
        let released = expectation(description: "List released")
        Queue.mainQueue().sync {
            let list = MemberList(released)
            let channel = PeerChannelMemberCategoriesContext { _ in }
            var second: Disposable?
            let first = channel.getContext(key: .recent, requestUpdate: false, updated: { _ in second?.dispose() }) { list }.0
            second = channel.getContext(key: .recent, requestUpdate: false, updated: { _ in XCTFail("Disposed reader received an update") }) { list }.0
            var seen: [ChannelMemberListLoadingState] = []
            let third = channel.getContext(key: .recent, requestUpdate: false, updated: { seen.append($0.loadingState) }) { list }.0
            list.send(.loading(initial: true))
            list.send(.ready(hasMore: true))
            XCTAssertEqual(seen, [.loading(initial: true), .ready(hasMore: true)])
            first.dispose()
            third.dispose()
        }
        wait(for: [released], timeout: 2)
    }

    func testQueuedDeliveryUsesMainAndDoesNotKeepClosedReadersAlive() {
        let released = expectation(description: "List released")
        let delivered = expectation(description: "Live reader updated")
        var channel: PeerChannelMemberCategoriesContext?
        var live: Disposable?
        var closed: Disposable?
        Queue.mainQueue().sync {
            let list = MemberList(released)
            channel = PeerChannelMemberCategoriesContext { _ in }
            live = channel!.getContext(key: .recent, requestUpdate: false, updated: { _ in
                XCTAssertTrue(Thread.isMainThread)
                delivered.fulfill()
            }) { list }.0
            var reader: NSObject? = NSObject()
            weak var retained: NSObject?
            retained = reader
            closed = channel!.getContext(key: .recent, requestUpdate: false, updated: { [reader] _ in
                XCTFail("Unexpected update for \(String(describing: reader))")
            }) { list }.0
            reader = nil
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                list.send(.ready(hasMore: true))
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            XCTAssertNotNil(retained)
            closed?.dispose()
            closed?.dispose()
            XCTAssertNil(retained)
        }
        wait(for: [delivered], timeout: 2)
        Queue.mainQueue().sync {
            channel = nil
            live?.dispose()
        }
        wait(for: [released], timeout: 2)
    }

    func testOnlyTheLastExpiredCategoryReleasesTheChannel() {
        let bots = expectation(description: "Bots list expired")
        let contacts = expectation(description: "Contacts list expired")
        var owner: PeerChannelMemberCategoriesContext?
        weak var channel: PeerChannelMemberCategoriesContext?
        var subscription: Disposable?
        var releases = 0
        Queue.mainQueue().sync {
            owner = PeerChannelMemberCategoriesContext { empty in
                XCTAssertTrue(owner === empty)
                owner = nil
                releases += 1
            }
            channel = owner
            let first = owner!.getContext(key: .bots(nil), requestUpdate: false, updated: { _ in }) { MemberList(bots) }
            subscription = owner!.getContext(key: .contacts(nil), requestUpdate: false, updated: { _ in }) { MemberList(contacts) }.0
            first.0.dispose()
        }
        wait(for: [bots], timeout: 2)
        Queue.mainQueue().sync {
            XCTAssertNotNil(channel)
            XCTAssertEqual(releases, 0)
            subscription?.dispose()
        }
        wait(for: [contacts], timeout: 2)
        Queue.mainQueue().sync {
            XCTAssertNil(channel)
            XCTAssertEqual(releases, 1)
            owner = nil
        }
    }

    func testResubscribingBeforeExpiryKeepsTheListAlive() {
        let released = expectation(description: "Shared list expired")
        var created = 0
        var expired = 0
        let channel = PeerChannelMemberCategoriesContext { _ in expired += 1 }
        Queue.mainQueue().sync {
            func subscribe() -> Disposable {
                channel.getContext(key: .contacts(nil), requestUpdate: false, updated: { _ in }) {
                    created += 1
                    return MemberList(released)
                }.0
            }
            let first = subscribe()
            let second = subscribe()
            first.dispose()
            second.dispose()
            let third = subscribe()
            XCTAssertEqual(created, 1)
            XCTAssertEqual(expired, 0)
            third.dispose()
        }
        wait(for: [released], timeout: 2)
        withExtendedLifetime(channel) {
            Queue.mainQueue().sync {
                XCTAssertEqual(expired, 1)
            }
        }
    }
}
