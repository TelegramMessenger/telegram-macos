import ClientTestSupport
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class PostboxReleaseTests: XCTestCase {
    private func stop(_ observe: (Postbox) -> Disposable) throws {
        _ = clientTestLogs
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("postbox-release-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for round in 0 ..< 40 {
            var observations: [Disposable] = []
            try autoreleasepool {
                let postbox = try XCTUnwrap(clientTestPostbox(root.appendingPathComponent("\(round)")))
                observations = (0 ..< 64).map { _ in observe(postbox) }
                (0 ..< 2).forEach { _ in Postbox.sharedQueue.sync {} }
            }
            DispatchQueue.concurrentPerform(iterations: observations.count) { observations[$0].dispose() }
        }
        Postbox.sharedQueue.sync {}
    }

    func testMessageActionsStoppedOffTheQueueLeaveTheReleaseToIt() throws {
        try stop { $0.installStoreMessageAction(peerId: PeerId(1)) { _, _ in } }
    }

    func testAThreadClosedAfterItsPostboxLeavesTheReleaseToTheQueue() throws {
        let thread = Promise<MessageHistoryViewExternalInput>()
        try stop {
            $0.aroundMessageHistoryViewForLocation(.thread(peerId: PeerId(1), threadId: 1, data: thread.get()), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10,
                                                   fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []).start()
        }
    }
}
