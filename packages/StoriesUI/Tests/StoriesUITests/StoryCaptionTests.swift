import ChatModeTypes
import InputTextView
import LoomCore
import TelegramCore
import XCTest
@testable import StoriesUI

final class StoryCaptionTests: XCTestCase {
    func testRepostShowsLoadedTextAndHidesAnEmptyOne() {
        var repost = StoryCaptionRepost(name: "Name", channel: true, group: false, placeholder: "Story", loadsText: true)
        XCTAssertTrue(repost.textVisible)
        repost.load("")
        XCTAssertFalse(repost.textVisible)
        XCTAssertEqual(repost.text, "")
        repost.load("text")
        XCTAssertTrue(repost.textVisible)
        repost.load(nil)
        XCTAssertFalse(repost.textVisible)
        XCTAssertEqual(repost.record, .record(["name": .string("Name"), "channel": .bool(true), "group": .bool(false), "text": .string("text"), "textVisible": .bool(false)]))
    }

    func testThePlaceThatThePageNamesOpensItsLinkAfterALongEmoji() throws {
        let state = StoryChromeCaptionState(), text = "A 👨‍👩‍👧 x.org" as NSString
        let emoji = text.range(of: "👨‍👩‍👧"), link = text.range(of: "x.org")
        state.value = try XCTUnwrap(ChatTextSpans(message: text as String, entities: [
            .init(range: emoji.location ..< NSMaxRange(emoji), type: .CustomEmoji(stickerPack: nil, fileId: 7)),
            .init(range: link.location ..< NSMaxRange(link), type: .Url),
        ], fontSize: 13, color: .white, linkColor: .white, codeColor: .white, emoji: .embedded([:]), link: { _, text in text }))
        XCTAssertEqual(state.value?.string, "A 🤡 x.org")
        XCTAssertEqual(state.link("5") as? String, "x.org")
        XCTAssertNil(state.link("11"))
        XCTAssertNil(state.link("pre:5"))
    }

    func testCodeReachesThePageWithItsLanguage() {
        let records = storyEntities("say let a = 1", [.init(range: 4 ..< 13, type: .Pre(language: "swift"))]).asList
        XCTAssertEqual(records?.first, .record(["type": "pre", "language": .string("swift"), "offset": .int(4), "length": .int(9)]))
        XCTAssertEqual(storyEntities("say hi", [.init(range: 0 ..< 3, type: .Bold)]), .list([.record(["type": "bold", "offset": .int(0), "length": .int(3)])]))
    }
}
