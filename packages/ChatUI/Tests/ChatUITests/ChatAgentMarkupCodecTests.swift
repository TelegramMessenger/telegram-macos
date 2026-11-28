import XCTest
@testable import ChatUI

final class ChatAgentMarkupCodecTests: XCTestCase {
    func testTagsRoundTripAndFollowARewrite() {
        let text = "Hello world 😀 and more"
        let emoji = (text as NSString).range(of: "😀")
        let ranges = [0 ..< 5, 6 ..< 11, emoji.location ..< emoji.location + emoji.length]
        let encoded = ChatAgentMarkupCodec.encode(text, ranges: ranges)
        XCTAssertEqual(encoded, "<f0>Hello</f0> <f1>world</f1> <f2>😀</f2> and more")
        XCTAssertEqual(ChatAgentMarkupCodec.decode(encoded!, count: 3)?.text, text)
        XCTAssertEqual(ChatAgentMarkupCodec.decode(encoded!, count: 3)?.ranges, ranges)
        let rewritten = ChatAgentMarkupCodec.decode("<f0>Hello</f0>, <f1>World</f1>! <f2>😀</f2> And more.", count: 3)
        XCTAssertEqual(rewritten?.text, "Hello, World! 😀 And more.")
        let result = rewritten!.text as NSString
        XCTAssertEqual(result.substring(with: NSRange(location: rewritten!.ranges[1].lowerBound, length: rewritten!.ranges[1].count)), "World")
        XCTAssertEqual(result.substring(with: NSRange(location: rewritten!.ranges[2].lowerBound, length: rewritten!.ranges[2].count)), "😀")
    }

    func testNestedAndIdenticalRangesSurvive() {
        let nested = ChatAgentMarkupCodec.encode("bold italic", ranges: [0 ..< 11, 5 ..< 11])
        XCTAssertEqual(nested, "<f0>bold <f1>italic</f1></f0>")
        XCTAssertEqual(ChatAgentMarkupCodec.decode(nested!, count: 2)?.ranges, [0 ..< 11, 5 ..< 11])
        let same = ChatAgentMarkupCodec.encode("both", ranges: [0 ..< 4, 0 ..< 4])
        XCTAssertEqual(ChatAgentMarkupCodec.decode(same!, count: 2)?.ranges, [0 ..< 4, 0 ..< 4])
    }

    func testBrokenMarkupIsRefused() {
        XCTAssertNil(ChatAgentMarkupCodec.encode("abcdef", ranges: [0 ..< 4, 2 ..< 6]))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f1>", count: 2))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f0>", count: 2))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0></f0>x", count: 1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f0><f0>b</f0>", count: 1))
    }
}
