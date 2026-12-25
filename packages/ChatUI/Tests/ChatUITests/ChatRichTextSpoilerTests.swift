import XCTest
@testable import ChatUI

final class ChatRichTextSpoilerTests: XCTestCase {
    func testHistoryFactoryCreatesIndependentSpoilerEffects() throws {
        guard #available(macOS 12, *) else { return }
        let first = RichEditorSpoilerEffect()
        let second = RichEditorSpoilerEffect()
        XCTAssertFalse(first.isRevealed)
        XCTAssertFalse(second.isRevealed)
        XCTAssertFalse(first.surface === second.surface)
    }
}
