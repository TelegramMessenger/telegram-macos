import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func todo(text: String = "Trip plan", textEntities: [MessageTextEntity] = [], items: [TelegramMediaTodo.Item], completedBy: [(Int32, PeerId)] = [],
                      group: Bool = false) -> TelegramMediaTodo {
        TelegramMediaTodo(flags: group ? [.othersCanComplete] : [], text: text, textEntities: textEntities, items: items,
                          completions: completedBy.map { TelegramMediaTodo.Completion(id: $0.0, date: 1_800_000_000, completedBy: $0.1) })
    }

    func testTodoWithCustomEmojiInTheTitleAndItemsBuildsACardWithEmbeddedEmoji() throws {
        try cardContext { context, peer, _ in
            let emoji = MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 9_001))
            let media = todo(text: "\u{1F600}\u{1F600} plan", textEntities: [emoji], items: [TelegramMediaTodo.Item(text: "\u{1F600} Book", entities: [MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 9_002))], id: 1)])
            let message = cardMessage(chat: peer, media: [media])
            XCTAssertTrue(ChatCompactTodoCard.handles(message, context: context))
            let source = try XCTUnwrap(ChatCompactTodoCard.source(message, context: context, presentation: theme, isIncoming: false))
            let card = try XCTUnwrap(ChatCompactTodoCard.make(source, blockWidth: 320))
            XCTAssertFalse((card.title as? TextViewLayout)?.embeddedItems.isEmpty ?? true)
            XCTAssertFalse((card.options[0].name as? TextViewLayout)?.embeddedItems.isEmpty ?? true)
        }
    }

    func testTodoWithALongCompleterNameTruncatesItAndWithAMissingCompleterOmitsIt() throws {
        try cardContext { context, peer, _ in
            let long = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(30)), name: String(repeating: "Wolfeschlegelstein", count: 8))
            let missingId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(31))
            let items = [TelegramMediaTodo.Item(text: "Book", entities: [], id: 1), TelegramMediaTodo.Item(text: "Pack", entities: [], id: 2)]
            let message = cardMessage(chat: peer, media: [todo(items: items, completedBy: [(1, long.id), (2, missingId)], group: true)], peers: [long])
            XCTAssertTrue(ChatCompactTodoCard.handles(message, context: context))
            let source = try XCTUnwrap(ChatCompactTodoCard.source(message, context: context, presentation: theme, isIncoming: false))
            let card = try XCTUnwrap(ChatCompactTodoCard.make(source, blockWidth: 320))
            let author = try XCTUnwrap(card.options[0].author)
            XCTAssertLessThanOrEqual(author.layoutSize.width, 320 - ChatCompactTodoCard.leftOptionInset + 0.5)
            XCTAssertNil(card.options[1].author)
        }
    }
}
