import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class ShareListTests: XCTestCase {
    func testAValueQueuedForTheMainThreadSurvivesTheEndOfItsSignal() {
        let queued = DispatchSemaphore(value: 0)
        let signal = Signal<Int, NoError> { subscriber in
            DispatchQueue.global().async {
                subscriber.putNext(1)
                queued.signal()
            }
            queued.wait()
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var values: [Int] = []
        let ended = expectation(description: "ended")
        _ = (signal |> onMainQueue(until: { _ in true })).start(next: { values.append($0) }, completed: { ended.fulfill() })
        waitForExpectations(timeout: 5)
        XCTAssertEqual(values, [1])
    }

    func testAListThatIsStillLoadingIsFollowedUntilItIsThere() {
        let source = ValuePipe<Int>()
        var values: [Int] = []
        let ended = expectation(description: "ended")
        _ = (source.signal() |> onMainQueue(until: { $0 > 1 })).start(next: { values.append($0) }, completed: { ended.fulfill() })
        for value in 0 ..< 5 { source.putNext(value) }
        waitForExpectations(timeout: 5)
        XCTAssertEqual(values, [0, 1, 2])
    }

    func testShareSlowModeUsesTheServerClock() {
        XCTAssertEqual(ShareHost.shareTimestamp(1_000, 120), 1_120)
        XCTAssertEqual(ShareHost.shareTimestamp(1_000, -30), 970)
    }

    func testShareSlowModeSkipsBoostersWhoRemovedRestrictions() {
        let group = testChannel(1, title: "Group", broadcast: false, groupFlags: [.slowModeEnabled])
        func blocker(required: Int32?, applied: Int32?) -> String? {
            let cached = CachedChannelData().withUpdatedBoostsToUnrestrict(required).withUpdatedAppliedBoosts(applied)
            return ShareHost.slowModeFailure([(group, cached)], unsentIds: [group.id], hasComment: true, timestamp: 0)?.blocker
        }
        XCTAssertNil(blocker(required: 2, applied: 2))
        XCTAssertEqual(blocker(required: 2, applied: 1), "pendingMessages")
        XCTAssertEqual(blocker(required: nil, applied: 2), "pendingMessages")
    }

    func testTheTranslationFollowsTheCopyProtectionOfTheChat() {
        let ada = EnginePeer.user(testUser(12))
        let openGroup = EnginePeer.legacyGroup(Self.group([])), lockedGroupCreator = EnginePeer.legacyGroup(Self.group([.copyProtectionEnabled], role: .creator(rank: nil)))
        let lockedChannelAdmin = EnginePeer.channel(testChannel(21, flags: [.copyProtectionEnabled], admin: true)), lockedChannelCreator = EnginePeer.channel(testChannel(21, flags: [.isCreator, .copyProtectionEnabled], admin: true))
        func canCopy(_ peer: EnginePeer, _ cachedData: EngineCachedPeerData? = nil, flags: EngineMessage.Flags = []) -> Bool {
            let message = EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            return TranslateHost.canCopyMessage(message, cachedData: cachedData, peer: peer)
        }
        XCTAssertTrue(canCopy(openGroup))
        XCTAssertFalse(canCopy(lockedGroupCreator))
        XCTAssertFalse(canCopy(lockedChannelAdmin))
        XCTAssertFalse(canCopy(lockedChannelCreator))
        XCTAssertFalse(canCopy(ada, CachedUserData().withUpdatedFlags(.copyProtectionEnabled)))
        XCTAssertFalse(canCopy(ada, CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)))
        XCTAssertTrue(canCopy(ada, CachedUserData()))
        XCTAssertFalse(canCopy(openGroup, flags: [.CopyProtected]))
        XCTAssertFalse(TranslateHost.canCopyMessage(nil, cachedData: nil, peer: openGroup))
    }

    private static func group(_ flags: TelegramGroupFlags, role: TelegramGroupRole = .member) -> TelegramGroup {
        TelegramGroup(id: testPeerId(Namespaces.Peer.CloudGroup, 20), title: "Group", photo: [], participantCount: 1, role: role, membership: .Member, flags: flags, defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }
}
