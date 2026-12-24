import Foundation
import XCTest
@testable import StoryRules

final class StoryCaptionMentionTests: XCTestCase {
    private func mention(_ text: String, at cursor: Int) -> StoryCaptionMention? { StoryCaptionMention(text: text, selection: cursor ..< cursor) }

    private func inserted(_ username: String, _ text: String, at cursor: Int) -> [String]? {
        guard let insertion = mention(text, at: cursor)?.insertion(of: username, in: text) else { return nil }
        var units = Array(text.utf16)
        units.replaceSubrange(insertion.range, with: insertion.text.utf16)
        return [units.prefix(insertion.cursor), units.dropFirst(insertion.cursor)].map { String(decoding: $0, as: UTF16.self) }
    }

    func testAUsernameIsFoundAroundTheCursor() {
        XCTAssertEqual(mention("hi @du", at: 6)?.query, "du")
        XCTAssertEqual(mention("hi @durov", at: 6)?.query, "du")
        XCTAssertEqual(mention("@", at: 1)?.query, "")
        XCTAssertEqual(mention("one,@two.@three", at: 15)?.query, "three")
        XCTAssertEqual(mention("👍 @du", at: 6)?.query, "du")
    }

    func testOtherTextIsNoMention() {
        XCTAssertNil(mention("mail@du", at: 7))
        XCTAssertNil(mention("hi du", at: 5))
        XCTAssertNil(mention("hi @du rov", at: 10))
        XCTAssertNil(mention("@du", at: 0))
        XCTAssertNil(mention("@du", at: 4))
        XCTAssertNil(mention("👍", at: 1))
        XCTAssertNil(StoryCaptionMention(text: "@durov", selection: 2 ..< 4))
    }

    func testAnInsertedUsernameEndsWithOneSpace() {
        XCTAssertEqual(inserted("durov", "hi @du", at: 6), ["hi @durov ", ""])
        XCTAssertEqual(inserted("durov", "hi @du and", at: 6), ["hi @durov ", "and"])
        XCTAssertEqual(inserted("durov", "👍 @duXY, ok", at: 6), ["👍 @durov ", ", ok"])
    }

    func testAWholeUsernameHasNothingAroundIt() {
        XCTAssertTrue(StoryCaptionMention.isWholeUsername(in: "hi @durov!", range: 3 ..< 9))
        XCTAssertFalse(StoryCaptionMention.isWholeUsername(in: "hi @durov!", range: 3 ..< 8))
        XCTAssertFalse(StoryCaptionMention.isWholeUsername(in: "mail@durov", range: 4 ..< 10))
        XCTAssertFalse(StoryCaptionMention.isWholeUsername(in: "hi @", range: 3 ..< 4))
    }
}
