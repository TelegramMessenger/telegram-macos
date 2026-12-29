import ChatMessageRules
import TelegramCore
import XCTest

final class ChatRichTextDraftStoreTests: XCTestCase {
    private final class Origin {}
    private let key = ChatRichTextDraftKey(accountId: 1, peerId: 2, threadId: nil, isWelcome: false)

    func testAChangedDraftInvalidatesTheRevisionsTakenBefore() {
        let store = ChatRichTextDraftStore<String, Origin>()
        XCTAssertTrue(store.set("one", for: key))
        let revision = store.captureRevision(for: key)
        XCTAssertFalse(store.set("one", for: key))
        XCTAssertTrue(revision.isValid)
        let other = ChatRichTextDraftKey(accountId: 1, peerId: 2, threadId: 3, isWelcome: false)
        XCTAssertTrue(store.set("other", for: other))
        XCTAssertTrue(revision.isValid)
        XCTAssertTrue(store.set("two", for: key))
        XCTAssertFalse(revision.isValid)
        XCTAssertEqual(store.value(for: key), "two")
    }

    func testTheOriginIsKeptWithTheDraftAndGoesWithIt() {
        let store = ChatRichTextDraftStore<String, Origin>()
        let origin = Origin()
        XCTAssertTrue(store.set("one", for: key, origin: origin))
        XCTAssertTrue(store.entry(for: key)?.origin === origin)
        XCTAssertTrue(store.set("one", for: key))
        XCTAssertNil(store.entry(for: key)?.origin)
        XCTAssertTrue(store.set(nil, for: key, origin: origin))
        XCTAssertNil(store.entry(for: key))
        XCTAssertFalse(store.set(nil, for: key, origin: origin))
    }

    func testAPageSurvivesTheAssistantDocument() throws {
        let page = InstantPage(blocks: [.paragraph(.bold(.plain("Hello")))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let document = try XCTUnwrap(ChatRichTextDraftEntry.assistantDocument(page))
        XCTAssertEqual(ChatRichTextDraftEntry.assistantPage(from: document), page)
        XCTAssertNil(ChatRichTextDraftEntry.assistantPage(from: Data([1, 2, 3])))
    }

    func testTheMediaOfAnArticleComeInTheOrderOfTheText() {
        func id(_ value: Int64) -> EngineMedia.Id { EngineMedia.Id(namespace: 0, id: value) }
        func picture(_ value: Int64) -> InstantPageBlock { .image(id: id(value), caption: caption, url: nil, webpageId: nil, spoiler: false) }
        let caption = InstantPageCaption(text: .plain("Caption"), credit: .empty)
        let media = Dictionary(uniqueKeysWithValues: (1 ... 12).map { value -> (EngineMedia.Id, EngineMedia) in
            (id(value), EngineMedia(TelegramMediaImage(imageId: id(value), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])))
        })
        let blocks: [InstantPageBlock] = [
            .paragraph(.plain("Text")), .document(id: id(12), caption: caption), picture(99), picture(3), .collage(items: [picture(11), .audio(id: id(4), caption: caption), picture(98), picture(2)], caption: caption),
            .map(latitude: 55.5, longitude: 37.25, zoom: 10, dimensions: PixelDimensions(width: 10, height: 10), caption: caption),
            .slideshow(items: [picture(1)], caption: caption), .audio(id: id(10), caption: caption),
            .details(title: .plain("More"), blocks: [picture(5), .details(title: .plain("Deep"), blocks: [.document(id: id(6), caption: caption)], expanded: true), .collage(items: [picture(7)], caption: caption)], expanded: false), picture(8),
        ]
        let page = InstantPage(blocks: blocks, media: media, isComplete: true, rtl: false, url: "", views: nil), found = page.blocks.flatMap(page.attachedMedia)
        XCTAssertEqual(found.map { $0.id?.id }, [12, 3, 11, 2, nil, 1, 10, 5, 6, 7, 8])
        let map = found.compactMap { $0 as? TelegramMediaMap }.first
        XCTAssertEqual(map?.latitude, 55.5)
        XCTAssertEqual(map?.longitude, 37.25)
        XCTAssertEqual(page.attachedMedia(blocks[1]).first?.id?.id, 12)
        XCTAssertEqual(page.attachedMedia(blocks[4]).compactMap { $0.id?.id }, [11, 2])
        XCTAssertEqual(page.attachedMedia(blocks[6]).first?.id?.id, 1)
        XCTAssertEqual(page.attachedMedia(blocks[7]).first?.id?.id, 10)
    }
}
