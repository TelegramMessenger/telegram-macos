import ChatHistoryModel
import ChatInputText
import Postbox
import TelegramCore
import XCTest

extension ChatHistoryMediaModeTests {
    func testAnEmojiOfTheDiceListIsSentAsDice() throws {
        let shared = try sharedCardAccount(), contents = AssistantContents(.welcomeMessages)
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        context.appConfiguration.data = .dictionary(["emojies_send_dice": .array([.string("🎲"), .string("❤\u{fe0f}")])])
        func sent(_ text: String, to namespace: PeerId.Namespace = Namespaces.Peer.CloudUser, in context: MediaModeTestContext) -> String? {
            let peerId = PeerId(namespace: namespace, id: ._internalFromInt64Value(2))
            _ = Sender.enqueue(input: ChatTextInputState(inputText: text), context: context, peerId: peerId, replyId: nil, threadId: nil, customChatContents: contents)
            guard contents.enqueued.count == 1, case let .message(text, _, _, media, _, _, _, _, _, _) = contents.enqueued[0] else { return nil }
            return (media?.media as? TelegramMediaDice).map { "dice \($0.emoji)\(text)" } ?? text
        }
        XCTAssertEqual(sent("🎲", in: context), "dice 🎲")
        XCTAssertEqual(sent("❤", in: context), "dice ❤")
        XCTAssertEqual(sent("🎲 1", in: context), "🎲 1")
        XCTAssertEqual(sent("🎲", to: Namespaces.Peer.SecretChat, in: context), "🎲")
        XCTAssertEqual(sent("🎲", in: shared), "🎲")
    }
}
