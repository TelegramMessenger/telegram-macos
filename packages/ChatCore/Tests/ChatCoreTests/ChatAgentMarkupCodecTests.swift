import XCTest
@testable import ChatCore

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

    func testWhatTheCodecAnswersBeforeRust() {
        XCTAssertEqual(ChatAgentMarkupCodec.encode("plain", ranges: []), "plain")
        XCTAssertNil(ChatAgentMarkupCodec.encode("abc", ranges: [-1 ..< 2]))
        XCTAssertNil(ChatAgentMarkupCodec.decode("plain", count: -1))
    }
}
