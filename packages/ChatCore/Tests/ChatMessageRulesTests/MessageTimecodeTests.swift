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

    func testLinksCountUTF16Units() {
        XCTAssertEqual(linkEntities(in: "😀 https://example.com/@user #tag"), [.init(range: 3 ..< 28, type: .Url)])
        XCTAssertEqual(linkEntities(in: "@user #tag /cmd"), [])
    }

    func testBridgeReturnsMentionsAndTimecodes() {
        XCTAssertEqual(mentionEntities(in: "/cmd @user #tag"), [.init(range: 5 ..< 10, type: .Mention)])
        let tc = MessageTextEntityType.Custom(type: ApplicationSpecificEntityType.Timecode)
        XCTAssertNil(addTimecodeEntities("0:10", entities: [], mediaDuration: nil))
        let existing: [MessageTextEntity] = [.init(range: 13 ..< 17, type: .Code)]
        XCTAssertEqual(addTimecodeEntities("😀 0:10 1:20 2:30", entities: existing, mediaDuration: 200), existing + [.init(range: 8 ..< 12, type: tc)])
    }
}
