import XCTest
import TelegramCore
@testable import ChatMessageRules

final class MessageTimecodeTests: XCTestCase {
    func testParseTimecodeStringValidAndInvalidInputs() {
        let valid: [(String, Double)] = [
            ("0:00", 0), ("00:00", 0), ("0:05", 5), ("1:23", 83), ("59:59", 3599), ("0:00:00", 0), ("1:02:03", 3723),
            ("47:59:59", 47 * 3600 + 59 * 60 + 59), ("001:02", 62), ("00000000000000000000000001:05", 65),
            ("00:00:000000000000000000000059", 59)
        ]
        for (input, expected) in valid { XCTAssertEqual(parseTimecodeString(input), expected, input) }
        for bad in [nil, "", "12", ":", ":05", "05:", "1::05", "60:00", "0:60", "48:00:00", "1:60:00", "1:00:60", "1:02:03:04", "-1:00", "+1:00", " 1:00", "1:00 ", "1:0a", "٠١:٢٣", "999999999999999999999999:00"] {
            XCTAssertNil(parseTimecodeString(bad), bad ?? "nil")
        }
    }

    func testMentionsEndAtDelimitersAndStayOutOfCommands() {
        let cases: [(String, [Range<Int>])] = [
            ("/start@my_bot hello @alice_123 #tag_1", [20 ..< 30]),
            ("/cmd @user #tag", [5 ..< 10]),
            ("@user.name", [0 ..< 5]),
            ("@a@b#c", [0 ..< 2, 2 ..< 4]),
            ("#tag@user", [4 ..< 9]),
            ("@user$end next", [0 ..< 9]),
            ("@user/cmd", []),
            ("@user./cmd", [0 ..< 5]),
            ("a/b@user", [3 ..< 8]),
            ("😀/cmd@bot @user", [11 ..< 16]),
            ("@", [0 ..< 0]),
            ("no names", []),
            ("", [])
        ]
        for (text, expected) in cases { XCTAssertEqual(mentionEntities(in: text), expected.map { .init(range: $0, type: .Mention) }, text) }
    }

    func testLinksCountUTF16Units() {
        XCTAssertEqual(linkEntities(in: "😀 https://example.com/@user #tag"), [.init(range: 3 ..< 28, type: .Url)])
        XCTAssertEqual(linkEntities(in: "@user #tag /cmd"), [])
    }

    func testTimecodesFitTheMediaAndStayOutOfOtherEntities() {
        let tc = MessageTextEntityType.Custom(type: ApplicationSpecificEntityType.Timecode)
        let text = "0:00 intro, (01:30) middle [1:00:00] end 2:00:00 too_far"
        XCTAssertEqual(addTimecodeEntities(text, entities: [], mediaDuration: 3600), [.init(range: 0 ..< 4, type: tc), .init(range: 13 ..< 18, type: tc), .init(range: 28 ..< 35, type: tc)])
        XCTAssertNil(addTimecodeEntities(text, entities: [], mediaDuration: nil))
        XCTAssertNil(addTimecodeEntities("no digits here", entities: [], mediaDuration: 600))
        XCTAssertNil(addTimecodeEntities("12345 without colon", entities: [], mediaDuration: 600))
        XCTAssertEqual(addTimecodeEntities("x0:10 (0:10) [0:20] 0:30abc 0:40a50 😀0:50", entities: [], mediaDuration: 600), [.init(range: 7 ..< 11, type: tc), .init(range: 14 ..< 18, type: tc), .init(range: 20 ..< 24, type: tc), .init(range: 38 ..< 42, type: tc)])
        XCTAssertNil(addTimecodeEntities("0:10", entities: [.init(range: 0 ..< 4, type: .Code)], mediaDuration: 600))
    }
    func testTimecodesKeepUnsortedAndEmptyExistingEntities() {
        let code = MessageTextEntityType.Custom(type: ApplicationSpecificEntityType.Timecode)
        let text = "😀 0:10 1:20 2:30"
        let existing: [MessageTextEntity] = [.init(range: 13 ..< 17, type: .Code), .init(range: 3 ..< 7, type: .Url), .init(range: 9 ..< 9, type: .Mention)]
        XCTAssertEqual(addTimecodeEntities(text, entities: existing, mediaDuration: 200), existing + [.init(range: 8 ..< 12, type: code)])
        XCTAssertEqual(parseTimecodeString(String(repeating: "0", count: 10_000) + ":59"), 59)
    }

}
