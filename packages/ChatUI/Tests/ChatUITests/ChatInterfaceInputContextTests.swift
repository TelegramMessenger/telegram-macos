import XCTest
import Postbox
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
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        var s = ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
        if editing {
            let msg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 100, text: input.inputText)
            s = s.updatedInterfaceState { $0.updatedEditState { _ in ChatEditState(message: msg, state: input) } }
        } else {
            s = s.updatedInterfaceState { $0.withUpdatedInputState(input) }
        }
        return botMenu ? s.updatingHeader { $0.botMenu = .init(commands: [], revealed: true, menuButton: .commands) } : s
    }

    func testQueryRangeAndTypeDetection() {
        for (text, cursor, includeContext) in [
            ("", 0, true), ("@alice", 0, true), ("😀", 1, true), ("@ foo", 5, true), ("@gif-bot cats", 13, true),
            ("@gif cats", 9, false), ("/starthello", 6, true), ("hi /start", 9, true), ("/start@bot", 10, true),
            ("foo@bar", 7, true), ("foo#bar", 7, true), ("foo:bar", 7, true), ("hi : ", 4, true),
            ("@alicebob", 6, true), ("#newsflash", 5, true), (":smileface", 6, true), ("hello @a-b", 10, true),
            ("@" + String(repeating: "a", count: 20), 21, true), ("1", 1, true), ("hello world", 11, true), ("hello1", 6, true),
            ("snake_case", 10, true), ("john_doe@mail_ru", 16, true), ("/start@my_bot", 13, true), (":thumbs_up", 10, true), ("hi :_", 5, true)
        ] {
            XCTAssertNil(textInputStateContextQueryRangeAndType(input(text, selection: cursor ..< cursor), includeContext: includeContext), text)
        }

        let cases: [(String, Range<Int>?, Bool, String, PossibleContextQueryTypes, String?)] = [
            ("@gif cats", nil, true, "gif", [.contextRequest], "cats"),
            ("@Bot_123 ", nil, true, "Bot_123", [.contextRequest], ""),
            ("@gif @alice", nil, false, "alice", [.mention], nil),
            ("@alice bob", 6 ..< 6, false, "alice", [.mention], nil),
            ("@alice bob", 6 ..< 6, true, "alice", [.contextRequest], "bob"),
            ("/", 1 ..< 1, true, "", [.command], nil),
            ("/start", 6 ..< 6, true, "start", [.command], nil),
            ("/cmd_123", 8 ..< 8, true, "cmd_123", [.command], nil),
            ("/start hello", 6 ..< 6, true, "start", [.command], nil),
            ("@", 1 ..< 1, true, "", .mention, nil),
            ("@alice", 6 ..< 6, true, "alice", .mention, nil),
            ("hello @alice", 12 ..< 12, true, "alice", .mention, nil),
            ("hello\n@alice", 12 ..< 12, true, "alice", .mention, nil),
            ("hello @alicebob", 12 ..< 12, true, "alice", .mention, nil),
            ("@" + String(repeating: "a", count: 19), nil, true, String(repeating: "a", count: 19), [.mention], nil),
            ("@john_", nil, true, "john_", .mention, nil),
            ("hello @_john_smith", nil, true, "_john_smith", .mention, nil),
            ("#", 1 ..< 1, true, "", .hashtag, nil),
            ("#black_friday", nil, true, "black_friday", .hashtag, nil),
            ("#news", 5 ..< 5, true, "news", .hashtag, nil),
            ("#news bob", 5 ..< 5, true, "news", .hashtag, nil),
            ("hi #news123", 11 ..< 11, true, "news123", .hashtag, nil),
            ("#привет", 7 ..< 7, true, "привет", .hashtag, nil),
            (":", 1 ..< 1, true, "", .emoji, nil),
            (":smile", 6 ..< 6, true, "smile", .emoji, nil),
            ("hi :", 4 ..< 4, true, "", .emoji, nil),
            ("hi :smile", 9 ..< 9, true, "smile", .emoji, nil),
            ("hi :a ", 4 ..< 4, true, "", .emoji, nil),
            ("hi 😀 there", 3 ..< 5, true, "😀", [.swapEmoji], nil),
            ("😀", nil, true, "😀", [.swapEmoji, .stickers], nil),
            ("hi 😀", nil, true, "😀", [.swapEmoji], nil),
            ("👍🏻", nil, true, "👍🏻", [.swapEmoji, .stickers], nil),
            ("❤️", nil, true, "❤️", [.swapEmoji, .stickers], nil),
            ("👨‍👩‍👧", nil, true, "👨‍👩‍👧", [.swapEmoji, .stickers], nil),
            ("a", nil, true, "a", [.emojiFast], nil),
            ("happy", nil, true, "happy", [.emojiFast], nil),
            ("привет", nil, true, "привет", [.emojiFast], nil),
            ("é", nil, true, "é", [.emojiFast], nil),
            ("e\u{0301}", nil, true, "e\u{0301}", [.emojiFast], nil),
            ("abcdefghijklmnopqrstuvwxyz", nil, true, "fghijklmnopqrstuvwxyz", [.emojiFast], nil)
        ]
        for (text, sel, includeContext, expectedQuery, expectedTypes, expectedRest) in cases {
            let result = textInputStateContextQueryRangeAndType(input(text, selection: sel), includeContext: includeContext)
            XCTAssertEqual(result.map { String(text[$0.0]) }, expectedQuery, text)
            XCTAssertEqual(result?.1, expectedTypes, text)
            XCTAssertEqual(result?.2.map { String(text[$0]) }, expectedRest, text)
        }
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
            (input(":smile1"), false, false, .emoji("smile1", firstWord: true)),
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
