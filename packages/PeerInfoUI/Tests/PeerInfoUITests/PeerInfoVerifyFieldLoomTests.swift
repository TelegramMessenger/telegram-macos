import XCTest
@testable import PeerInfoUI
import LoomCore
import TelegramCore

final class PeerInfoVerifyFieldLoomTests: XCTestCase {
    static let behaviors = [
        "1. The verification modal always carries the Loom footer field",
        "2. The confirm reads the Loom field's draft text and entities with no legacy fallback",
        "3. An empty or unreported description is sent as nil with nil entities",
        "4. A description without entities is sent with nil entities",
        "5. Custom emoji typed into the field reach the server as CustomEmoji entities",
        "6. The latest report wins (the modal reports once, on confirm)",
    ]

    func testUnreportedDraftIsNil() {
        let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
        let update = PeerInfoVerifyFieldLoomLibrary.update(draft: draft)
        guard case let .enabled(description, entities) = update else { return XCTFail(Self.behaviors[1]) }
        XCTAssertNil(description, Self.behaviors[2])
        XCTAssertNil(entities, Self.behaviors[2])
    }

    func testReportedDescriptionWithoutEntities() {
        let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
        draft.apply("Official", .list([]))
        let update = PeerInfoVerifyFieldLoomLibrary.update(draft: draft)
        guard case let .enabled(description, entities) = update else { return XCTFail(Self.behaviors[1]) }
        XCTAssertEqual(description, "Official", Self.behaviors[1])
        XCTAssertNil(entities, Self.behaviors[3])
    }

    func testEmptyDescriptionIsNil() {
        let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
        draft.apply("", .list([]))
        let update = PeerInfoVerifyFieldLoomLibrary.update(draft: draft)
        guard case let .enabled(description, entities) = update else { return XCTFail(Self.behaviors[2]) }
        XCTAssertNil(description, Self.behaviors[2])
        XCTAssertNil(entities, Self.behaviors[2])
    }

    func testCustomEmojiBecomeEntities() {
        let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
        let text = "Team 🙂"
        let offset = ("Team " as NSString).length
        let emoji: Value = .record(["type": .string("customEmoji"), "offset": .int(offset), "length": .int(("🙂" as NSString).length), "text": .string("🙂"), "fileId": .string("5368324170671202286")])
        draft.apply(text, .list([emoji]))
        XCTAssertTrue(draft.isSet, Self.behaviors[4])
        XCTAssertEqual(draft.text, text, Self.behaviors[4])
        let customEmoji = draft.entities.compactMap { entity -> Int64? in
            if case let .CustomEmoji(_, fileId) = entity.type { return fileId }
            return nil
        }
        XCTAssertEqual(customEmoji, [5368324170671202286], Self.behaviors[4])
        XCTAssertEqual(draft.entities.first?.range, offset ..< offset + 2, Self.behaviors[4])

        let update = PeerInfoVerifyFieldLoomLibrary.update(draft: draft)
        guard case let .enabled(description, entities) = update else { return XCTFail(Self.behaviors[4]) }
        XCTAssertEqual(description, text, Self.behaviors[4])
        XCTAssertEqual(entities, draft.entities, Self.behaviors[4])
    }

    func testLatestReportWins() {
        let draft = PeerInfoVerifyFieldLoomLibrary.Draft()
        draft.apply("First", .list([]))
        draft.apply("Second", .list([]))
        XCTAssertEqual(draft.text, "Second", Self.behaviors[5])
    }
}
