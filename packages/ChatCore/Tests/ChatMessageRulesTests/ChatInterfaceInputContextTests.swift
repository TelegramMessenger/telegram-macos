import ChatMessageRules
import XCTest

final class ChatInterfaceInputContextTests: XCTestCase {
    func testQueryRangeAndTypeDetection() {
        for (text, cursor, includeContext) in [
            ("", 0, true), ("@alice", 0, true), ("😀", 1, true), ("@ foo", 5, true), ("@gif-bot cats", 13, true),
            ("@gif cats", 9, false), ("/starthello", 6, true), ("hi /start", 9, true), ("/start@bot", 10, true),
            ("foo@bar", 7, true), ("foo#bar", 7, true), ("foo:bar", 7, true), ("hi : ", 4, true),
            ("@alicebob", 6, true), ("#newsflash", 5, true), (":smileface", 6, true), ("hello @a-b", 10, true),
            ("@" + String(repeating: "a", count: 20), 21, true), ("1", 1, true), ("hello world", 11, true), ("hello1", 6, true),
            ("snake_case", 10, true), ("john_doe@mail_ru", 16, true), ("/start@my_bot", 13, true), (":thumbs_up", 10, true), ("hi :_", 5, true)
        ] {
            XCTAssertNil(textInputContextQueryRangeAndType(in: text, selection: cursor ..< cursor, includeContext: includeContext), text)
        }
        for (text, selection) in [("x😀a", 3 ..< 4), ("😀word", 2 ..< 6), ("😀👍 ok", 2 ..< 7),
                                  ("😀" + String(repeating: "a", count: 1024), 2 ..< 1026), ("x😀", 1 ..< 4)] {
            XCTAssertNil(textInputContextQueryRangeAndType(in: text, selection: selection, includeContext: false), text)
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
            ("hi @j😀 ok", 5 ..< 10, false, "j", .mention, nil),
            ("x😀a", 1 ..< 3, false, "😀", [.swapEmoji], nil),
            ("x😀a", 3 ..< 3, false, "😀", [.swapEmoji], nil),
            (String(repeating: "中", count: 400) + "😀a", 400 ..< 402, false, "😀", [.swapEmoji], nil),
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
        for (text, selection, includeContext, expectedQuery, expectedTypes, expectedRest) in cases {
            let result = textInputContextQueryRangeAndType(in: text, selection: selection ?? (text.utf16.count ..< text.utf16.count), includeContext: includeContext)
            XCTAssertEqual(result.map { String(text[$0.0]) }, expectedQuery, text)
            XCTAssertEqual(result?.1, expectedTypes, text)
            XCTAssertEqual(result?.2.map { String(text[$0]) }, expectedRest, text)
        }
    }
}
