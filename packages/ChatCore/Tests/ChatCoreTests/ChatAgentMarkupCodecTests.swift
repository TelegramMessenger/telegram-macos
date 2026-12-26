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

    func testNestedAndIdenticalRangesSurvive() {
        let nested = ChatAgentMarkupCodec.encode("bold italic", ranges: [0 ..< 11, 5 ..< 11])
        XCTAssertEqual(nested, "<f0>bold <f1>italic</f1></f0>")
        XCTAssertEqual(ChatAgentMarkupCodec.decode(nested!, count: 2)?.ranges, [0 ..< 11, 5 ..< 11])
        let same = ChatAgentMarkupCodec.encode("both", ranges: [0 ..< 4, 0 ..< 4])
        XCTAssertEqual(same, "<f0><f1>both</f1></f0>")
        XCTAssertEqual(ChatAgentMarkupCodec.decode(same!, count: 2)?.ranges, [0 ..< 4, 0 ..< 4])
    }

    func testEncodeBoundaryOrderingAdjacentAndOutOfOrderRanges() {
        XCTAssertEqual(ChatAgentMarkupCodec.encode("plain", ranges: []), "plain")
        XCTAssertEqual(ChatAgentMarkupCodec.encode("", ranges: []), "")
        XCTAssertEqual(ChatAgentMarkupCodec.encode("HelloWorld", ranges: [0 ..< 5, 5 ..< 10]), "<f0>Hello</f0><f1>World</f1>")
        XCTAssertEqual(ChatAgentMarkupCodec.encode("bold italic", ranges: [0 ..< 4, 0 ..< 11]), "<f1><f0>bold</f0> italic</f1>")
        XCTAssertEqual(ChatAgentMarkupCodec.encode("bold italic", ranges: [5 ..< 11, 0 ..< 11]), "<f1>bold <f0>italic</f0></f1>")
        let deep = ChatAgentMarkupCodec.encode("abcdef", ranges: [2 ..< 4, 0 ..< 6, 1 ..< 5, 0 ..< 6])
        XCTAssertEqual(deep, "<f1><f3>a<f2>b<f0>cd</f0>e</f2>f</f3></f1>")
        let decodedDeep = ChatAgentMarkupCodec.decode(deep!, count: 4)
        XCTAssertEqual(decodedDeep?.text, "abcdef")
        XCTAssertEqual(decodedDeep?.ranges, [2 ..< 4, 0 ..< 6, 1 ..< 5, 0 ..< 6])
    }

    func testEncodeRejectsInvalidAndOverlappingRanges() {
        XCTAssertNil(ChatAgentMarkupCodec.encode("abc", ranges: [-1 ..< 2]))
        XCTAssertNil(ChatAgentMarkupCodec.encode("abc", ranges: [0 ..< 4]))
        XCTAssertNil(ChatAgentMarkupCodec.encode("abc", ranges: [1 ..< 1]))
        XCTAssertNil(ChatAgentMarkupCodec.encode("", ranges: [0 ..< 0]))
        XCTAssertNil(ChatAgentMarkupCodec.encode("abcdef", ranges: [0 ..< 4, 2 ..< 6]))
        XCTAssertNil(ChatAgentMarkupCodec.encode("abcdef", ranges: [0 ..< 6, 1 ..< 4, 3 ..< 5]))
    }

    func testDecodePreservesNonTagAngleBracketsAndHandlesMultiDigitAndLeadingZeroTags() {
        let zero = ChatAgentMarkupCodec.decode("plain <tag> <f1000> <f> </f> <F0> <f0 > <f0", count: 0)
        XCTAssertEqual(zero?.text, "plain <tag> <f1000> <f> </f> <F0> <f0 > <f0")
        XCTAssertEqual(zero?.ranges, [])
        XCTAssertNil(ChatAgentMarkupCodec.decode("plain", count: -1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>x</f0>", count: 0))

        let leadingZero = ChatAgentMarkupCodec.decode("<f00>a</f0> <f001>b</f01>", count: 2)
        XCTAssertEqual(leadingZero?.text, "a b")
        XCTAssertEqual(leadingZero?.ranges, [0 ..< 1, 2 ..< 3])

        let literal = ChatAgentMarkupCodec.decode("x < <f0>a <f1000> b</f0> > y", count: 1)
        XCTAssertEqual(literal?.text, "x < a <f1000> b > y")
        XCTAssertEqual(literal?.ranges, [4 ..< 15])

        let zwj = "👨‍👩‍👧‍👦"
        let zwjLen = (zwj as NSString).length
        let encodedZWJ = ChatAgentMarkupCodec.encode("hi \(zwj)!", ranges: [3 ..< 3 + zwjLen])
        XCTAssertEqual(encodedZWJ, "hi <f0>\(zwj)</f0>!")
        let decodedZWJ = ChatAgentMarkupCodec.decode(encodedZWJ!, count: 1)
        XCTAssertEqual(decodedZWJ?.text, "hi \(zwj)!")
        XCTAssertEqual(decodedZWJ?.ranges, [3 ..< 3 + zwjLen])
    }

    func testBrokenMarkupIsRefused() {
        XCTAssertNil(ChatAgentMarkupCodec.encode("abcdef", ranges: [0 ..< 4, 2 ..< 6]))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f1>", count: 2))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f0>", count: 2))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0></f0>x", count: 1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a</f0><f0>b</f0>", count: 1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>unclosed", count: 1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("extra</f0>", count: 1))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f0>a<f1>b</f0>c</f1>", count: 2))
        XCTAssertNil(ChatAgentMarkupCodec.decode("<f1>out of range</f1>", count: 1))
    }
}
