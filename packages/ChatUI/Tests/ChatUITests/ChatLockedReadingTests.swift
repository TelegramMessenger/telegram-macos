import TelegramContext
@_spi(Testing) import TelegramCore
import XCTest
@testable import ChatUI

private let anna = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), accessHash: .personal(5), firstName: "Anna")

extension ChatHistoryMediaModeTests {
    private func openUnread(_ lock: AppLockState) throws -> (chat: OpenChat, last: EngineMessage.Id) {
        let chat = try makeChat()
        chat.seed([anna], (1 ... 3).map { id in
            EngineTestStoreMessage(id: EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_790_000_000 + id * 60, flags: [.Incoming],
                         tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: anna.id, text: "message \(id)", attributes: [], media: [])
        }, unread: 1)
        chat.context.lockState = lock
        chat.open(anna)
        return (chat, EngineMessage.Id(peerId: anna.id, namespace: Namespaces.Message.Cloud, id: 3))
    }

    func testAnOpenChatIsReadOnlyAfterTheScreenIsUnlocked() throws {
        var lock = AppLockState()
        lock.isScreenLocked = true
        let (chat, last) = try openUnread(lock)
        XCTAssertEqual(chat.context.reads.count, 0)
        XCTAssertEqual(chat.chat.visibleMessageIdsForReading([last]), [])
        chat.context.lockState = AppLockState()
        XCTAssertTrue(chat.reach { chat.context.reads.last?.index.id == last })
        XCTAssertEqual(chat.chat.visibleMessageIdsForReading([last]), [last])
    }

    func testAPasscodeKeepsTheVisibleMessagesUnread() throws {
        let (chat, last) = try openUnread(AppLockState())
        XCTAssertTrue(chat.reach { chat.context.reads.last?.index.id == last })
        XCTAssertEqual(chat.chat.visibleMessageIdsForReading([last]), [last])
        chat.context.lockState.isPasscodeLocked = true
        XCTAssertEqual(chat.chat.visibleMessageIdsForReading([last]), [])
        XCTAssertFalse(chat.chat.canInteractiveRead())
    }
}
