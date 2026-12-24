import XCTest
import TelegramCore
@testable import ChatCore
@testable import ChatUI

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

    func testGenerateTextEntitiesAcrossFiltersDelimitersUrlsAndOverlaps() {
        let cases: [(String, EnabledEntityTypes, [MessageTextEntity])] = [
            ("/start@my_bot hello @alice_123 #tag_1 #привет_2", [.command, .mention, .hashtag], [.init(range: 0 ..< 13, type: .BotCommand), .init(range: 20 ..< 30, type: .Mention), .init(range: 31 ..< 37, type: .Hashtag), .init(range: 38 ..< 47, type: .Hashtag)]),
            ("/cmd @user #tag", [.mention], [.init(range: 5 ..< 10, type: .Mention)]),
            ("/cmd @user #tag", [.command], [.init(range: 0 ..< 4, type: .BotCommand)]),
            ("/cmd @user #tag", [.hashtag], [.init(range: 11 ..< 15, type: .Hashtag)]),
            ("/cmd @user #tag", [], []),
            ("foo/bar /ok", [.command], [.init(range: 8 ..< 11, type: .BotCommand)]),
            ("a./cmd", [.command], [.init(range: 2 ..< 6, type: .BotCommand)]),
            ("a./cmd", [.command, .external], []),
            ("@user.name", [.mention], [.init(range: 0 ..< 5, type: .Mention)]),
            ("@user.name", [.mention, .external], [.init(range: 0 ..< 10, type: .Mention)]),
            ("@a@b#c", [.mention, .hashtag], [.init(range: 0 ..< 2, type: .Mention), .init(range: 2 ..< 4, type: .Mention), .init(range: 4 ..< 6, type: .Hashtag)]),
            ("/", [.command], [.init(range: 0 ..< 0, type: .BotCommand)]),
            ("@user$end next", [.mention], [.init(range: 0 ..< 9, type: .Mention)]),
            ("@user/cmd", [.command, .mention], []),
            ("😀/cmd @user", [.command, .mention], [.init(range: 2 ..< 6, type: .BotCommand), .init(range: 7 ..< 12, type: .Mention)]),
            ("visit https://example.com/@user #tag", [.url, .mention, .hashtag], [.init(range: 6 ..< 31, type: .Url), .init(range: 32 ..< 36, type: .Hashtag)])
        ]
        for (text, types, expected) in cases { XCTAssertEqual(generateTextEntities(text, enabledTypes: types), expected, text) }
        let existing = [MessageTextEntity(range: 0 ..< 10, type: .Bold)]
        XCTAssertEqual(generateTextEntities("@alice #bob", enabledTypes: [.mention, .hashtag], currentEntities: existing), existing)
    }

    func testAddLocallyGeneratedEntitiesTimecodesAndPhoneNumbers() {
        let tc = MessageTextEntityType.Custom(type: ApplicationSpecificEntityType.Timecode)
        let text = "0:00 intro, (01:30) middle [1:00:00] end 2:00:00 too_far"
        XCTAssertEqual(addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: [], mediaDuration: 3600), [.init(range: 0 ..< 4, type: tc), .init(range: 13 ..< 18, type: tc), .init(range: 28 ..< 35, type: tc)])
        XCTAssertNil(addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: [], mediaDuration: nil))
        XCTAssertNil(addLocallyGeneratedEntities("no digits here", enabledTypes: [.timecode, .phoneNumber], entities: [], mediaDuration: 600))
        XCTAssertNil(addLocallyGeneratedEntities("12345 without colon", enabledTypes: [.timecode], entities: [], mediaDuration: 600))
        XCTAssertEqual(addLocallyGeneratedEntities("x0:10 (0:10) [0:20] 0:30abc 0:40a50 😀0:50", enabledTypes: [.timecode], entities: [], mediaDuration: 600), [.init(range: 7 ..< 11, type: tc), .init(range: 14 ..< 18, type: tc), .init(range: 20 ..< 24, type: tc), .init(range: 38 ..< 42, type: tc)])
        XCTAssertNil(addLocallyGeneratedEntities("0:10", enabledTypes: [.timecode], entities: [.init(range: 0 ..< 4, type: .Code)], mediaDuration: 600))
        let withPhone = addLocallyGeneratedEntities("Call +1 415 555 2671 at 0:15", enabledTypes: [.phoneNumber, .timecode], entities: [], mediaDuration: 600)
        XCTAssertTrue(withPhone?.contains(.init(range: 24 ..< 28, type: tc)) == true && withPhone?.contains { $0.type == .PhoneNumber } == true)
    }
}
