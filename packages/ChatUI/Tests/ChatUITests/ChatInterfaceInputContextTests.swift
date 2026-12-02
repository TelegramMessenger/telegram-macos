import XCTest
import Postbox
import TelegramCore
import InputView
import ChatHistoryModel
@testable import ChatUI

final class ChatInterfaceInputContextTests: XCTestCase {
    private func input(_ text: String, selection: Range<Int>? = nil, attributes: [ChatTextInputAttribute] = []) -> ChatTextInputState {
        let count = text.utf16.count
        return ChatTextInputState(inputText: text, selectionRange: selection ?? (count ..< count), attributes: attributes)
    }

    private func presentationState(
        input: ChatTextInputState,
        editing: Bool = false,
        botMenuRevealed: Bool = false
    ) -> ChatPresentationInterfaceState {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
        var state = ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
        if editing {
            let message = Message(
                stableId: 1,
                stableVersion: 0,
                id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: 100,
                flags: [],
                tags: [],
                globalTags: [],
                localTags: [],
                customTags: [],
                forwardInfo: nil,
                author: nil,
                text: input.inputText,
                attributes: [],
                media: [],
                peers: SimpleDictionary(),
                associatedMessages: SimpleDictionary(),
                associatedMessageIds: [],
                associatedMedia: [:],
                associatedThreadInfo: nil,
                associatedStories: [:]
            )
            let editState = ChatEditState(message: message, state: input)
            state = state.updatedInterfaceState { $0.updatedEditState { _ in editState } }
        } else {
            state = state.updatedInterfaceState { $0.withUpdatedInputState(input) }
        }
        if botMenuRevealed {
            state = state.updateBotMenu { _ in
                ChatPresentationInterfaceState.BotMenu(commands: [], revealed: true, menuButton: .commands)
            }
        }
        return state
    }

    func testEmptyAndCursorEdgeCases() {
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("@alice", selection: 0 ..< 0)))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("😀", selection: 1 ..< 1)))
    }

    func testContextRequestQueries() {
        let simple = textInputStateContextQueryRangeAndType(input("@gif cats"))
        XCTAssertEqual(simple.map { String("@gif cats"[$0.0]) }, "gif")
        XCTAssertEqual(simple?.1, [.contextRequest])
        XCTAssertEqual(simple?.2.map { String("@gif cats"[$0]) }, "cats")

        let emptyQuery = textInputStateContextQueryRangeAndType(input("@Bot_123 "))
        XCTAssertEqual(emptyQuery.map { String("@Bot_123 "[$0.0]) }, "Bot_123")
        XCTAssertEqual(emptyQuery?.1, [.contextRequest])
        XCTAssertEqual(emptyQuery?.2.map { String("@Bot_123 "[$0]) }, "")

        XCTAssertNil(textInputStateContextQueryRangeAndType(input("@ foo")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("@gif-bot cats")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("@gif cats"), includeContext: false))

        let fallbackMention = textInputStateContextQueryRangeAndType(input("@gif @alice"), includeContext: false)
        XCTAssertEqual(fallbackMention.map { String("@gif @alice"[$0.0]) }, "alice")
        XCTAssertEqual(fallbackMention?.1, [.mention])
        XCTAssertNil(fallbackMention?.2)
    }

    func testCommandQueries() {
        for (text, cursor, expected) in [
            ("/", 1, ""),
            ("/start", 6, "start"),
            ("/cmd_123", 8, "cmd_123"),
            ("/start hello", 6, "start"),
        ] {
            let result = textInputStateContextQueryRangeAndType(input(text, selection: cursor ..< cursor))
            XCTAssertEqual(result.map { String(text[$0.0]) }, expected, text)
            XCTAssertEqual(result?.1, [.command], text)
            XCTAssertNil(result?.2, text)
        }

        XCTAssertNil(textInputStateContextQueryRangeAndType(input("/starthello", selection: 6 ..< 6)))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("hi /start")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("/start@bot")))
    }

    func testMentionHashtagAndEmojiTriggerRules() {
        for (text, cursor, expectedQuery, expectedType) in [
            ("@", 1, "", PossibleContextQueryTypes.mention),
            ("@alice", 6, "alice", PossibleContextQueryTypes.mention),
            ("hello @alice", 12, "alice", PossibleContextQueryTypes.mention),
            ("hello\n@alice", 12, "alice", PossibleContextQueryTypes.mention),
            ("hello @alicebob", 12, "alice", PossibleContextQueryTypes.mention),
            ("#", 1, "", PossibleContextQueryTypes.hashtag),
            ("#news", 5, "news", PossibleContextQueryTypes.hashtag),
            ("#news bob", 5, "news", PossibleContextQueryTypes.hashtag),
            ("hi #news123", 11, "news123", PossibleContextQueryTypes.hashtag),
            ("#привет", 7, "привет", PossibleContextQueryTypes.hashtag),
            (":", 1, "", PossibleContextQueryTypes.emoji),
            (":smile", 6, "smile", PossibleContextQueryTypes.emoji),
            ("hi :", 4, "", PossibleContextQueryTypes.emoji),
            ("hi :smile", 9, "smile", PossibleContextQueryTypes.emoji),
            ("hi :a ", 4, "", PossibleContextQueryTypes.emoji),
        ] {
            let result = textInputStateContextQueryRangeAndType(input(text, selection: cursor ..< cursor))
            XCTAssertEqual(result.map { String(text[$0.0]) }, expectedQuery, text)
            XCTAssertEqual(result?.1, expectedType, text)
            XCTAssertNil(result?.2, text)
        }

        let mentionBeforeSpaceNoContext = textInputStateContextQueryRangeAndType(input("@alice bob", selection: 6 ..< 6), includeContext: false)
        XCTAssertEqual(mentionBeforeSpaceNoContext.map { String("@alice bob"[$0.0]) }, "alice")
        XCTAssertEqual(mentionBeforeSpaceNoContext?.1, [.mention])
        XCTAssertNil(mentionBeforeSpaceNoContext?.2)

        let contextRegardlessOfCursor = textInputStateContextQueryRangeAndType(input("@alice bob", selection: 6 ..< 6), includeContext: true)
        XCTAssertEqual(contextRegardlessOfCursor.map { String("@alice bob"[$0.0]) }, "alice")
        XCTAssertEqual(contextRegardlessOfCursor?.1, [.contextRequest])
        XCTAssertEqual(contextRegardlessOfCursor?.2.map { String("@alice bob"[$0]) }, "bob")

        for (text, cursor) in [
            ("foo@bar", 7),
            ("foo#bar", 7),
            ("foo:bar", 7),
            ("hi : ", 4),
            ("@alicebob", 6),
            ("#newsflash", 5),
            (":smileface", 6),
            ("hello @a-b", 10),
        ] {
            XCTAssertNil(textInputStateContextQueryRangeAndType(input(text, selection: cursor ..< cursor)), text)
        }

        let nineteen = "@" + String(repeating: "a", count: 19)
        let withinLimit = textInputStateContextQueryRangeAndType(input(nineteen))
        XCTAssertEqual(withinLimit.map { String(nineteen[$0.0]) }, String(repeating: "a", count: 19))
        XCTAssertEqual(withinLimit?.1, [.mention])

        let twenty = "@" + String(repeating: "a", count: 20)
        XCTAssertNil(textInputStateContextQueryRangeAndType(input(twenty)))
    }

    func testEmojiSelectionTrailingEmojiAndEmojiFast() {
        let swapSelected = textInputStateContextQueryRangeAndType(input("hi 😀 there", selection: 3 ..< 5))
        XCTAssertEqual(swapSelected.map { String("hi 😀 there"[$0.0]) }, "😀")
        XCTAssertEqual(swapSelected?.1, [.swapEmoji])

        let startEmoji = textInputStateContextQueryRangeAndType(input("😀"))
        XCTAssertEqual(startEmoji.map { String("😀"[$0.0]) }, "😀")
        XCTAssertEqual(startEmoji?.1, [.swapEmoji, .stickers])

        let midEmoji = textInputStateContextQueryRangeAndType(input("hi 😀"))
        XCTAssertEqual(midEmoji.map { String("hi 😀"[$0.0]) }, "😀")
        XCTAssertEqual(midEmoji?.1, [.swapEmoji])

        let skinTone = textInputStateContextQueryRangeAndType(input("👍🏻"))
        XCTAssertEqual(skinTone.map { String("👍🏻"[$0.0]) }, "👍🏻")
        XCTAssertEqual(skinTone?.1, [.swapEmoji, .stickers])

        let heart = textInputStateContextQueryRangeAndType(input("❤️"))
        XCTAssertEqual(heart.map { String("❤️"[$0.0]) }, "❤️")
        XCTAssertEqual(heart?.1, [.swapEmoji, .stickers])

        let family = textInputStateContextQueryRangeAndType(input("👨‍👩‍👧"))
        XCTAssertEqual(family.map { String("👨‍👩‍👧"[$0.0]) }, "👨‍👩‍👧")
        XCTAssertEqual(family?.1, [.swapEmoji, .stickers])

        XCTAssertNil(textInputStateContextQueryRangeAndType(input("1")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("hello world")))
        XCTAssertNil(textInputStateContextQueryRangeAndType(input("hello1")))

        for word in ["a", "happy", "привет", "é", "e\u{0301}"] {
            let fast = textInputStateContextQueryRangeAndType(input(word))
            XCTAssertEqual(fast.map { String(word[$0.0]) }, word, word)
            XCTAssertEqual(fast?.1, [.emojiFast], word)
        }

        let longLetters = "abcdefghijklmnopqrstuvwxyz"
        let longFast = textInputStateContextQueryRangeAndType(input(longLetters))
        XCTAssertEqual(longFast.map { String(longLetters[$0.0]) }, String(longLetters.suffix(21)))
        XCTAssertEqual(longFast?.1, [.emojiFast])
    }

    func testInputContextQueryMappingEditingAndBotMenu() {
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("#tag")), includeContext: true),
            .hashtag("tag")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("@alice")), includeContext: true),
            .mention(query: "alice", includeRecent: true)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("hi @alice")), includeContext: true),
            .mention(query: "alice", includeRecent: false)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("/help")), includeContext: true),
            .command("help")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("@gif dogs")), includeContext: true),
            .contextRequest(addressName: "gif", query: "dogs")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("👍🏻")), includeContext: true),
            .stickers("👍")
        )

        let animatedEmojiInput = input("😀", attributes: [.animated(0 ..< 2, "😀", 99, nil, nil)])
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: animatedEmojiInput), includeContext: true),
            .none
        )

        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input(":")), includeContext: true),
            .emoji("", firstWord: false)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input(":smile")), includeContext: true),
            .emoji("smile", firstWord: false)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input(":smile1")), includeContext: true),
            .emoji("smile1", firstWord: true)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("happy")), includeContext: true),
            .emoji("happy", firstWord: true)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("hi 😀")), includeContext: true),
            .none
        )

        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("@gif dogs"), editing: true), includeContext: true),
            .contextRequest(addressName: "gif", query: "dogs")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("@alice"), editing: true), includeContext: true),
            .mention(query: "alice", includeRecent: false)
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input(":smile"), editing: true), includeContext: true),
            .emoji("smile", firstWord: false)
        )
        for text in ["#tag", "/help", "😀", "happy"] {
            XCTAssertEqual(
                inputContextQueryForChatPresentationIntefaceState(presentationState(input: input(text), editing: true), includeContext: true),
                .none,
                text
            )
        }

        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("hello world"), botMenuRevealed: true), includeContext: true),
            .command("")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("@alice"), botMenuRevealed: true), includeContext: true),
            .command("")
        )
        XCTAssertEqual(
            inputContextQueryForChatPresentationIntefaceState(presentationState(input: input("#tag"), editing: true, botMenuRevealed: true), includeContext: true),
            .none
        )
    }

    func testContextQueryBenchmark() {
        let samples: [ChatTextInputState] = [
            input("hello world this is a regular message"),
            input("hello @alice_123"),
            input("@gif cute kittens"),
            input("/start"),
            input("check out #telegram_news"),
            input("feeling :happy"),
            input("happy"),
            input("hi 😀"),
            input("😀"),
            input("hi 😀 there", selection: 3 ..< 5),
        ]
        var checksum = 0
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< 2_000 {
            for sample in samples {
                if let (range, types, extra) = textInputStateContextQueryRangeAndType(sample) {
                    checksum &+= Int(types.rawValue)
                    checksum &+= sample.inputText.distance(from: range.lowerBound, to: range.upperBound)
                    if let extra {
                        checksum &+= sample.inputText.distance(from: extra.lowerBound, to: extra.upperBound)
                    }
                }
            }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print(String(format: "ChatInterfaceInputContextBench elapsed=%.4fs checksum=%d", elapsed, checksum))
        XCTAssertGreaterThan(checksum, 0)
    }
}
