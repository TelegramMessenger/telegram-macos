import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class FirstReadTests: FolderTests {
    func testAChatIsReadBeforeTheWaitingWritesUnlessItsOwnStateIsAmongThem() throws {
        let postbox = try XCTUnwrap(testPostbox(root)), seen = Atomic<[String]>(value: []), held = DispatchSemaphore(value: 0), done = expectation(description: "every step")
        let saved = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7)), other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8))
        let note = { (step: String) in _ = seen.modify { $0 + [step] }; done.fulfill() }
        done.expectedFulfillmentCount = 6
        _ = postbox.transaction { _ in held.wait() }.start()
        _ = postbox.savingChatState(of: saved) { _ in note("save") }.start()
        _ = postbox.transaction { transaction in
            _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: other, namespace: Namespaces.Message.Local, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [],
                                                      globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])], location: .Random)
            note("write")
        }.start()
        for (name, chat) in [("saved", saved), ("other", other)] {
            let reading = postbox.transaction { _ in } |> mapToSignal { history(of: .peer(peerId: chat, threadId: nil), in: postbox) }
            _ = postbox.first(reading, of: chat).start(next: { note("\(name) \($0.0.entries.count)") })
        }
        _ = postbox.transaction { _ in note("last") }.start()
        held.signal()
        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["other 0", "save", "write", "other 1", "last", "saved 0"])
    }
}
