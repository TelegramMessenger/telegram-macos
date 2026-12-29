import XCTest
import TelegramCore
import InputView
import ChatHistoryModel
@testable import ChatUI
@testable import ChatCore

final class ChatInterfaceInputContextTests: XCTestCase {
    private func input(_ text: String, selection: Range<Int>? = nil, attributes: [ChatTextInputAttribute] = []) -> ChatTextInputState {
        ChatTextInputState(inputText: text, selectionRange: selection ?? (text.utf16.count ..< text.utf16.count), attributes: attributes)
    }

    private func state(_ input: ChatTextInputState, editing: Bool = false, botMenu: Bool = false) -> ChatPresentationInterfaceState {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        var s = ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
        if editing {
            let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 100, text: input.inputText)
            s = s.updatedInterfaceState { $0.updatedEditState { _ in ChatEditState(message: msg, state: input) } }
        } else {
            s = s.updatedInterfaceState { $0.withUpdatedInputState(input) }
        }
        return botMenu ? s.updatingHeader { $0.botMenu = .init(commands: [], revealed: true, menuButton: .commands) } : s
    }

    func testInputContextQueryMappingEditingAndBotMenu() {
        let cases: [(ChatTextInputState, Bool, Bool, ChatPresentationInputQuery)] = [
            (input("#tag"), false, false, .hashtag("tag")),
            (input("@alice"), false, false, .mention(query: "alice", includeRecent: true)),
            (input("hi @alice"), false, false, .mention(query: "alice", includeRecent: false)),
            (input("/help"), false, false, .command("help")),
            (input("@gif dogs"), false, false, .contextRequest(addressName: "gif", query: "dogs")),
            (input("👍🏻"), false, false, .stickers("👍")),
            (input("😀", attributes: [.animated(0 ..< 2, "😀", 99, nil, nil)]), false, false, .none),
            (input(":"), false, false, .emoji("", firstWord: false)),
            (input(":smile"), false, false, .emoji("smile", firstWord: false)),
            (input(":smile1"), false, false, .emoji("smile1", firstWord: false)),
            (input(":3"), false, false, .emoji("3", firstWord: true)),
            (input("happy"), false, false, .emoji("happy", firstWord: true)),
            (input("hi 😀"), false, false, .none),
            (input("@gif dogs"), true, false, .contextRequest(addressName: "gif", query: "dogs")),
            (input("@alice"), true, false, .mention(query: "alice", includeRecent: false)),
            (input(":smile"), true, false, .emoji("smile", firstWord: false)),
            (input("#tag"), true, false, .none),
            (input("/help"), true, false, .none),
            (input("😀"), true, false, .none),
            (input("happy"), true, false, .none),
            (input("hello world"), false, true, .command("")),
            (input("@alice"), false, true, .command("")),
            (input("#tag"), true, true, .none)
        ]
        for (text, editing, botMenu, expected) in cases {
            XCTAssertEqual(inputContextQueryForChatPresentationIntefaceState(state(text, editing: editing, botMenu: botMenu), includeContext: true), expected, text.inputText)
        }
    }
}
