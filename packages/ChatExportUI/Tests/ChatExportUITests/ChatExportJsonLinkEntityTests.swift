import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import ChatExportUI

final class ChatExportJsonLinkEntityTests: XCTestCase {
    private func runs(_ text: String, _ entities: [MessageTextEntity]) -> [String] {
        ChatExportHtmlWriter.textEntitiesJSON(text: text, entities: entities).map { run in
            [run["type"] as? String, run["text"] as? String, run["href"] as? String, (run["user_id"] as? Int64).map(String.init)].compactMap { $0 }.joined(separator: "|")
        }
    }

    func testAFormattedWordInsideALinkKeepsTheLinkTarget() {
        XCTAssertEqual(runs("read the docs here", [
            MessageTextEntity(range: 0 ..< 18, type: .TextUrl(url: "https://example.com")),
            MessageTextEntity(range: 9 ..< 13, type: .Bold),
        ]), ["text_link|read the |https://example.com", "text_link|docs|https://example.com", "text_link| here|https://example.com"])
    }

    func testAFormattedNameInsideAMentionKeepsTheUser() {
        let user = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let result = runs("hi Ada", [
            MessageTextEntity(range: 3 ..< 6, type: .TextMention(peerId: user)),
            MessageTextEntity(range: 3 ..< 4, type: .Italic),
        ])
        XCTAssertEqual(result.map { $0.components(separatedBy: "|").prefix(2).joined(separator: "|") }, ["plain|hi ", "mention_name|A", "mention_name|da"])
    }

    func testACustomEmojiInsideALinkKeepsItsDocumentAndTheLinkTarget() {
        let result = ChatExportHtmlWriter.textEntitiesJSON(text: "go 👍 now", entities: [
            MessageTextEntity(range: 0 ..< 9, type: .TextUrl(url: "https://example.com")),
            MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: 77)),
        ])
        XCTAssertEqual(result.map { $0["type"] as? String }, ["text_link", "text_link", "text_link"])
        XCTAssertEqual(result.map { $0["href"] as? String }, Array(repeating: "https://example.com", count: 3))
        XCTAssertEqual(result.map { $0["document_id"] as? Int64 }, [nil, 77, nil])
        XCTAssertEqual(result[1]["text"] as? String, "👍")
    }

    func testACustomEmojiWithoutALinkIsStillExportedAsACustomEmoji() {
        let result = ChatExportHtmlWriter.textEntitiesJSON(text: "👍 hi", entities: [
            MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 77)),
        ])
        XCTAssertEqual(result.map { $0["type"] as? String }, ["custom_emoji", "plain"])
        XCTAssertEqual(result.map { $0["document_id"] as? Int64 }, [77, nil])
    }

    func testOverlappingStylesWithoutALinkStillUseTheLastEntity() {
        XCTAssertEqual(runs("bold italic", [
            MessageTextEntity(range: 0 ..< 11, type: .Bold),
            MessageTextEntity(range: 5 ..< 11, type: .Italic),
        ]), ["bold|bold ", "italic|italic"])
    }
}
