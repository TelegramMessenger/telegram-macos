import Foundation
import XCTest
@testable import ChatUI

final class ChatAIRewriteWordRangesTests: XCTestCase {
    func testWordRangesMatchNonWhitespaceRunsAcrossAsciiUnicodeAndEmoji() {
        let sample = "  Hello\tworld\n\r😀👍  café\u{00A0}bar\u{3000}baz  "
        let full = NSRange(location: 0, length: sample.utf16.count)
        let ranges = ChatAIRewriteMotion.wordRanges(in: sample, within: full)
        let words = ranges.map { (sample as NSString).substring(with: $0) }
        XCTAssertEqual(words, ["Hello", "world", "😀👍", "café", "bar", "baz"])
        XCTAssertEqual(ranges[2], NSRange(location: 15, length: 4))
    }

    func testWordRangesRespectSubrangeClampingAndLimit() {
        let sample = "alpha beta gamma delta epsilon"
        let sub = NSRange(location: 3, length: 15)
        let subRanges = ChatAIRewriteMotion.wordRanges(in: sample, within: sub)
        XCTAssertEqual(subRanges.map { (sample as NSString).substring(with: $0) }, ["ha", "beta", "gamma", "d"])

        let outOfBounds = NSRange(location: 20, length: 100)
        let clamped = ChatAIRewriteMotion.wordRanges(in: sample, within: outOfBounds)
        XCTAssertEqual(clamped.map { (sample as NSString).substring(with: $0) }, ["ta", "epsilon"])

        XCTAssertTrue(ChatAIRewriteMotion.wordRanges(in: "   \t\n ", within: NSRange(location: 0, length: 6)).isEmpty)
        XCTAssertTrue(ChatAIRewriteMotion.wordRanges(in: "", within: NSRange(location: 0, length: 0)).isEmpty)
        XCTAssertTrue(ChatAIRewriteMotion.wordRanges(in: sample, within: NSRange(location: 0, length: sample.utf16.count), limit: 0).isEmpty)

        let limited = ChatAIRewriteMotion.wordRanges(in: sample, within: NSRange(location: 0, length: sample.utf16.count), limit: 2)
        XCTAssertEqual(limited.map { (sample as NSString).substring(with: $0) }, ["alpha", "beta"])
    }
}
