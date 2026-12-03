import XCTest
import TelegramCore
@testable import ChatUI

final class MessageTimecodeTests: XCTestCase {
    func testParseTimecodeStringValidFormatsAndBoundaries() {
        XCTAssertEqual(parseTimecodeString("0:00"), 0)
        XCTAssertEqual(parseTimecodeString("00:00"), 0)
        XCTAssertEqual(parseTimecodeString("0:05"), 5)
        XCTAssertEqual(parseTimecodeString("1:23"), 83)
        XCTAssertEqual(parseTimecodeString("59:59"), 3599)
        XCTAssertEqual(parseTimecodeString("0:00:00"), 0)
        XCTAssertEqual(parseTimecodeString("1:02:03"), 3723)
        XCTAssertEqual(parseTimecodeString("47:59:59"), 47 * 3600 + 59 * 60 + 59)
        XCTAssertEqual(parseTimecodeString("001:02"), 62)
        XCTAssertEqual(parseTimecodeString("00000000000000000000000001:05"), 65)
        XCTAssertEqual(parseTimecodeString("00:00:000000000000000000000059"), 59)
    }

    func testParseTimecodeStringRejectsInvalidInputs() {
        XCTAssertNil(parseTimecodeString(nil))
        XCTAssertNil(parseTimecodeString(""))
        XCTAssertNil(parseTimecodeString("12"))
        XCTAssertNil(parseTimecodeString(":"))
        XCTAssertNil(parseTimecodeString(":05"))
        XCTAssertNil(parseTimecodeString("05:"))
        XCTAssertNil(parseTimecodeString("1::05"))
        XCTAssertNil(parseTimecodeString("60:00"))
        XCTAssertNil(parseTimecodeString("0:60"))
        XCTAssertNil(parseTimecodeString("48:00:00"))
        XCTAssertNil(parseTimecodeString("1:60:00"))
        XCTAssertNil(parseTimecodeString("1:00:60"))
        XCTAssertNil(parseTimecodeString("1:02:03:04"))
        XCTAssertNil(parseTimecodeString("-1:00"))
        XCTAssertNil(parseTimecodeString("+1:00"))
        XCTAssertNil(parseTimecodeString(" 1:00"))
        XCTAssertNil(parseTimecodeString("1:00 "))
        XCTAssertNil(parseTimecodeString("1:0a"))
        XCTAssertNil(parseTimecodeString("٠١:٢٣"))
        XCTAssertNil(parseTimecodeString("999999999999999999999999:00"))
    }

    func testGenerateTextEntitiesCommandsMentionsAndHashtags() {
        let text = "/start@my_bot hello @alice_123 #tag_1 #привет_2"
        let entities = generateTextEntities(text, enabledTypes: [.command, .mention, .hashtag])
        XCTAssertEqual(entities, [
            MessageTextEntity(range: 0 ..< 13, type: .BotCommand),
            MessageTextEntity(range: 20 ..< 30, type: .Mention),
            MessageTextEntity(range: 31 ..< 37, type: .Hashtag),
            MessageTextEntity(range: 38 ..< 47, type: .Hashtag),
        ])
    }

    func testGenerateTextEntitiesRespectsEnabledTypesFilter() {
        let text = "/cmd @user #tag"
        XCTAssertEqual(
            generateTextEntities(text, enabledTypes: [.mention]),
            [MessageTextEntity(range: 5 ..< 10, type: .Mention)]
        )
        XCTAssertEqual(
            generateTextEntities(text, enabledTypes: [.command]),
            [MessageTextEntity(range: 0 ..< 4, type: .BotCommand)]
        )
        XCTAssertEqual(
            generateTextEntities(text, enabledTypes: [.hashtag]),
            [MessageTextEntity(range: 11 ..< 15, type: .Hashtag)]
        )
        XCTAssertEqual(generateTextEntities(text, enabledTypes: []), [])
    }

    func testGenerateTextEntitiesDelimiterAndExternalModeRules() {
        XCTAssertEqual(
            generateTextEntities("foo/bar /ok", enabledTypes: [.command]),
            [MessageTextEntity(range: 8 ..< 11, type: .BotCommand)]
        )
        XCTAssertEqual(
            generateTextEntities("a./cmd", enabledTypes: [.command]),
            [MessageTextEntity(range: 2 ..< 6, type: .BotCommand)]
        )
        XCTAssertEqual(
            generateTextEntities("a./cmd", enabledTypes: [.command, .external]),
            []
        )
        XCTAssertEqual(
            generateTextEntities("@user.name", enabledTypes: [.mention]),
            [MessageTextEntity(range: 0 ..< 5, type: .Mention)]
        )
        XCTAssertEqual(
            generateTextEntities("@user.name", enabledTypes: [.mention, .external]),
            [MessageTextEntity(range: 0 ..< 10, type: .Mention)]
        )
    }

    func testGenerateTextEntitiesAdjacentMarkersNonDelimitersAndSurrogates() {
        XCTAssertEqual(
            generateTextEntities("@a@b#c", enabledTypes: [.mention, .hashtag]),
            [
                MessageTextEntity(range: 0 ..< 2, type: .Mention),
                MessageTextEntity(range: 2 ..< 4, type: .Mention),
                MessageTextEntity(range: 4 ..< 6, type: .Hashtag),
            ]
        )
        XCTAssertEqual(
            generateTextEntities("/", enabledTypes: [.command]),
            [MessageTextEntity(range: 0 ..< 0, type: .BotCommand)]
        )
        XCTAssertEqual(
            generateTextEntities("@user$end next", enabledTypes: [.mention]),
            [MessageTextEntity(range: 0 ..< 9, type: .Mention)]
        )
        XCTAssertEqual(
            generateTextEntities("@user/cmd", enabledTypes: [.command, .mention]),
            []
        )
        XCTAssertEqual(
            generateTextEntities("😀/cmd @user", enabledTypes: [.command, .mention]),
            [
                MessageTextEntity(range: 2 ..< 6, type: .BotCommand),
                MessageTextEntity(range: 7 ..< 12, type: .Mention),
            ]
        )
    }

    func testGenerateTextEntitiesDetectsUrlsAndSkipsOverlappingParsedEntities() {
        let text = "visit https://example.com/@user #tag"
        let entities = generateTextEntities(text, enabledTypes: [.url, .mention, .hashtag])
        XCTAssertEqual(entities, [
            MessageTextEntity(range: 6 ..< 31, type: .Url),
            MessageTextEntity(range: 32 ..< 36, type: .Hashtag),
        ])

        let existing = [MessageTextEntity(range: 0 ..< 10, type: .Bold)]
        let withCurrent = generateTextEntities("@alice #bob", enabledTypes: [.mention, .hashtag], currentEntities: existing)
        XCTAssertEqual(withCurrent, [
            MessageTextEntity(range: 0 ..< 10, type: .Bold),
        ])
    }

    func testAddLocallyGeneratedEntitiesTimecodesAndDurationCutoff() {
        let text = "0:00 intro, (01:30) middle [1:00:00] end 2:00:00 too_far"
        let result = addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: [], mediaDuration: 3600)
        XCTAssertEqual(result, [
            MessageTextEntity(range: 0 ..< 4, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
            MessageTextEntity(range: 13 ..< 18, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
            MessageTextEntity(range: 28 ..< 35, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
        ])

        XCTAssertNil(addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: [], mediaDuration: nil))
        XCTAssertNil(addLocallyGeneratedEntities("no digits here", enabledTypes: [.timecode, .phoneNumber], entities: [], mediaDuration: 600))
        XCTAssertNil(addLocallyGeneratedEntities("12345 without colon", enabledTypes: [.timecode], entities: [], mediaDuration: 600))
    }

    func testAddLocallyGeneratedEntitiesTimecodePrefixOverlapAndEdgeCases() {
        let text = "x0:10 (0:10) [0:20] 0:30abc 0:40a50 😀0:50"
        let result = addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: [], mediaDuration: 600)
        XCTAssertEqual(result, [
            MessageTextEntity(range: 7 ..< 11, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
            MessageTextEntity(range: 14 ..< 18, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
            MessageTextEntity(range: 20 ..< 24, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
            MessageTextEntity(range: 38 ..< 42, type: .Custom(type: ApplicationSpecificEntityType.Timecode)),
        ])

        let existing = [MessageTextEntity(range: 0 ..< 4, type: .Code)]
        XCTAssertNil(addLocallyGeneratedEntities("0:10", enabledTypes: [.timecode], entities: existing, mediaDuration: 600))

        let phoneText = "Call +1 415 555 2671 at 0:15"
        let withPhone = addLocallyGeneratedEntities(phoneText, enabledTypes: [.phoneNumber, .timecode], entities: [], mediaDuration: 600)
        XCTAssertEqual(withPhone?.contains(MessageTextEntity(range: 24 ..< 28, type: .Custom(type: ApplicationSpecificEntityType.Timecode))), true)
        XCTAssertEqual(withPhone?.contains { $0.type == .PhoneNumber }, true)
    }

    func testMessageTimecodeMicroBenchmark() {
        let timecodes = ["0:00", "01:23", "59:59", "1:02:03", "47:59:59", "48:00:00", "invalid", "12:34:56:78", "00:05"]
        let caption = "0:00 Intro\n(01:15) Overview\n[12:30] Deep dive into @telegram #updates\n1:02:45 Q&A 😀1:10:00 Outro 99:99"
        let start = CFAbsoluteTimeGetCurrent()
        var checksum = 0.0
        for _ in 0 ..< 4000 {
            for item in timecodes {
                if let value = parseTimecodeString(item) {
                    checksum += value
                }
            }
        }
        let parseElapsed = CFAbsoluteTimeGetCurrent() - start

        let scanStart = CFAbsoluteTimeGetCurrent()
        var entityCount = 0
        for _ in 0 ..< 2000 {
            if let entities = addLocallyGeneratedEntities(caption, enabledTypes: [.timecode], entities: [], mediaDuration: 5000) {
                entityCount += entities.count
            }
            entityCount += generateTextEntities(caption, enabledTypes: [.command, .mention, .hashtag]).count
        }
        let scanElapsed = CFAbsoluteTimeGetCurrent() - scanStart
        print(String(format: "MessageTimecodeBench parse=%.4fs scan=%.4fs checksum=%.0f count=%d", parseElapsed, scanElapsed, checksum, entityCount))
        XCTAssertGreaterThan(checksum, 0)
        XCTAssertEqual(entityCount, 2000 * (5 + 2))
    }
}
