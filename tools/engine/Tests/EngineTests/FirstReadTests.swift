import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class FirstReadTests: FolderTests {
    private let seen = Atomic<[String]>(value: [])

    private func note(_ step: String) {
        _ = seen.modify { $0 + [step] }
    }

    func testOnlyWhatIsFollowedGoesBeforeTheWaitingWrites() throws {
        let postbox = try XCTUnwrap(testPostbox(root))
        let saved = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8))
        let data = TelegramEngine.EngineData(accountPeerId: saved, postbox: postbox)
        let held = DispatchSemaphore(value: 0)
        let done = expectation(description: "the last step")

        _ = postbox.transaction { _ in held.wait() }.start()
        _ = postbox.savingChatState(of: saved) { _ in self.note("save") }.start()
        _ = postbox.transaction { _ in self.note("write") }.start()
        _ = postbox.first(history(of: .peer(peerId: saved, threadId: nil), in: postbox), of: saved).start(next: { _ in self.note("saved chat") })
        _ = postbox.first(history(of: .peer(peerId: other, threadId: nil), in: postbox), of: other).start(next: { _ in
            self.note("other chat")
            _ = postbox.transaction { _ in self.note("nested write") }.start()
        })
        _ = data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("single read") })
        _ = data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("followed") })
        _ = postbox.transaction { _ in self.note("last") }.start(completed: { done.fulfill() })
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["other chat", "followed", "save", "write", "saved chat", "nested write", "single read", "last"])
    }
}
