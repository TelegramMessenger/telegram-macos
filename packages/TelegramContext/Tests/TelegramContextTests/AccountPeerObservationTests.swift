import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class AccountPeerObservationTests: XCTestCase {
    private typealias Trial = AudioTranscription.TrialState

    private func user(_ name: String, premium: Bool) -> TelegramUser {
        TelegramUser(id: PeerId(1), accessHash: nil, firstName: name, lastName: nil, username: nil,
                     phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [],
                     emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                     profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testPremiumObserverAllocationBudget() {
        Queue.mainQueue().sync {
            let peers = ValuePromise<EnginePeer?>(.user(user("A", premium: true)))
            var updates = 0
            func observe() -> Disposable {
                observeAccountPeer(peers.get(), trial: {
                    XCTFail("A Premium account should not open a trial view")
                    return .never()
                }, updatePeer: { _, _ in updates += 1 }, updateTrial: { _ in })
            }
            observe().dispose()
            let count = 128
            #if os(macOS)
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            #endif
            let observers = (0..<count).map { _ in observe() }
            #if os(macOS)
            malloc_zone_statistics(nil, &after)
            #endif
            observers.forEach { $0.dispose() }
            peers.set(nil)
            XCTAssertEqual(updates, count + 1)
            #if os(macOS)
            XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 35 * count)
            #endif
        }
    }

    func testPeerAndTrialLifetimesAcrossRenamesAndTierChanges() {
        Queue.mainQueue().sync {
            let peers = ValuePipe<EnginePeer?>()
            var peerStarts = 0
            var peerStops = 0
            let source = Signal<EnginePeer?, NoError> { subscriber in
                peerStarts += 1
                let disposable = peers.signal().start(next: subscriber.putNext)
                return ActionDisposable {
                    peerStops += 1
                    disposable.dispose()
                }
            }
            var trials: [(Trial) -> Void] = []
            var trialStops = 0
            var names: [String?] = []
            var tiers: [Bool] = []
            var states: [Trial] = []
            let token = observeAccountPeer(source, trial: {
                Signal { subscriber in
                    trials.append(subscriber.putNext)
                    return ActionDisposable { trialStops += 1 }
                }
            }, updatePeer: { peer, premium in
                names.append((peer as? TelegramUser)?.firstName)
                tiers.append(premium)
            }, updateTrial: { states.append($0) })
            defer { token.dispose() }
            XCTAssertEqual(peerStarts, 1)
            peers.putNext(.user(user("A", premium: true)))
            XCTAssertTrue(trials.isEmpty)
            XCTAssertEqual(states, [Trial(remainingCount: 1)])
            peers.putNext(.user(user("B", premium: false)))
            XCTAssertEqual(trials.count, 1)
            let limited = Trial(cooldownUntilTime: 1234, remainingCount: 0)
            trials.first?(limited)
            peers.putNext(.user(user("C", premium: false)))
            XCTAssertEqual(trials.count, 1)
            XCTAssertEqual(trialStops, 0)
            peers.putNext(.user(user("C", premium: true)))
            XCTAssertEqual(trialStops, 1)
            trials.first?(Trial(remainingCount: 99))
            peers.putNext(nil)
            XCTAssertEqual(trials.count, 2)
            trials.last?(Trial(remainingCount: 4))
            token.dispose()
            peers.putNext(.user(user("D", premium: true)))
            trials.last?(Trial(remainingCount: 9))
            XCTAssertEqual(names, ["A", "B", "C", "C", nil])
            XCTAssertEqual(tiers, [true, false, false, true, false])
            XCTAssertEqual(states, [Trial(remainingCount: 1), limited, Trial(remainingCount: 1), Trial(remainingCount: 4)])
            XCTAssertEqual(peerStops, 1)
            XCTAssertEqual(trialStops, 2)
        }
    }

    func testPeerCallbackCanUpgradeBeforeTheTrialStarts() {
        Queue.mainQueue().sync {
            let peers = ValuePipe<EnginePeer?>()
            var starts = 0
            var states: [Trial] = []
            let token = observeAccountPeer(peers.signal(), trial: {
                starts += 1
                return .single(Trial(remainingCount: 9))
            }, updatePeer: { _, premium in
                if !premium {
                    peers.putNext(.user(self.user("Paid", premium: true)))
                }
            }, updateTrial: { states.append($0) })
            defer { token.dispose() }
            peers.putNext(nil)
            XCTAssertEqual(starts, 0)
            XCTAssertEqual(states, [Trial(remainingCount: 1)])
        }
    }

    func testTierChangesDuringTrialReplayKeepOnlyTheNewestSubscription() {
        Queue.mainQueue().sync {
            let peers = ValuePipe<EnginePeer?>()
            var readers: [(Trial) -> Void] = []
            var stopped: [Int] = []
            var values: [Int32] = []
            let token = observeAccountPeer(peers.signal(), trial: {
                Signal { subscriber in
                    let index = readers.count
                    readers.append(subscriber.putNext)
                    if index == 0 {
                        subscriber.putNext(Trial(remainingCount: 5))
                        subscriber.putNext(Trial(remainingCount: 99))
                    }
                    return ActionDisposable { stopped.append(index) }
                }
            }, updatePeer: { _, _ in }, updateTrial: { state in
                values.append(state.remainingCount)
                if state.remainingCount == 5 {
                    peers.putNext(.user(self.user("Paid", premium: true)))
                    peers.putNext(.user(self.user("Free", premium: false)))
                }
            })
            peers.putNext(nil)
            XCTAssertEqual(readers.count, 2)
            XCTAssertEqual(stopped, [0])
            readers.last?(Trial(remainingCount: 7))
            token.dispose()
            XCTAssertEqual(stopped, [0, 1])
            XCTAssertEqual(values, [5, 1, 7])
        }
    }

    func testTrialObservationAllocationBudget() {
        Queue.mainQueue().sync {
            let peers = ValuePromise<EnginePeer?>(.user(user("Free", premium: false)))
            let trial = ValuePromise(Trial(remainingCount: 5))
            var updates = 0
            func observe() -> Disposable {
                observeAccountPeer(peers.get(), trial: { trial.get() }, updatePeer: { _, _ in }, updateTrial: { _ in updates += 1 })
            }
            observe().dispose()
            let count = 128
            #if os(macOS)
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            #endif
            let observers = (0..<count).map { _ in observe() }
            #if os(macOS)
            malloc_zone_statistics(nil, &after)
            #endif
            observers.forEach { $0.dispose() }
            trial.set(Trial(remainingCount: 7))
            XCTAssertEqual(updates, count + 1)
            #if os(macOS)
            XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 26 * count)
            #endif
        }
    }

    func testDisposingWithQueuedPeerAndTrialUpdatesReleasesCallbacks() {
        let drained = expectation(description: "main queue drained")
        Queue.mainQueue().sync {
            let peers = ValuePipe<EnginePeer?>()
            let trial = ValuePipe<Trial>()
            weak var captured: NSObject?
            let token = MetaDisposable()
            autoreleasepool {
                let owner = NSObject()
                captured = owner
                token.set(observeAccountPeer(peers.signal(), trial: { trial.signal() }, updatePeer: { [owner] _, premium in
                    XCTAssertIdentical(owner, captured)
                    XCTAssertFalse(premium)
                }, updateTrial: { [owner] _ in XCTFail("Disposed trial reached \(owner)") }))
            }
            peers.putNext(nil)
            let paid = self.user("Paid", premium: true)
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                trial.putNext(Trial(remainingCount: 7))
                peers.putNext(.user(paid))
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
            token.dispose()
            XCTAssertNil(captured)
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
    }

    func testWorkerUpdatesReachMainAndReleaseCallbacksOnDisposal() {
        let delivered = expectation(description: "trial delivered")
        let peers = ValuePipe<EnginePeer?>()
        weak var captured: NSObject?
        let disposable = MetaDisposable()
        autoreleasepool {
            let owner = NSObject()
            captured = owner
            disposable.set(observeAccountPeer(peers.signal(), trial: {
                Signal { subscriber in
                    DispatchQueue.global().async {
                        subscriber.putNext(Trial(remainingCount: 7))
                    }
                    return EmptyDisposable
                }
            }, updatePeer: { [owner] peer, premium in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertNil(peer)
                XCTAssertFalse(premium)
                XCTAssertIdentical(owner, captured)
            }, updateTrial: { state in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(state.remainingCount, 7)
                delivered.fulfill()
            }))
        }
        XCTAssertNotNil(captured)
        DispatchQueue.global().async {
            peers.putNext(nil)
        }
        wait(for: [delivered], timeout: 3)
        Queue.mainQueue().sync { disposable.dispose() }
        XCTAssertNil(captured)
    }
}
