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
}
