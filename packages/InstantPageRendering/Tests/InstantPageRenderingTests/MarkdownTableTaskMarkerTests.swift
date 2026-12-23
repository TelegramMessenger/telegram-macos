import TelegramCore
import XCTest
@testable import InstantPageRendering

@available(macOS 12.0, *)
final class MarkdownTableTaskMarkerTests: XCTestCase {
    func testCheckboxReplacesOnlyAStandaloneMarker() {
        XCTAssertEqual(markdownSubstituteTaskMarkerPrefix(.plain("[]")), .plain("\u{2610}"))
        XCTAssertEqual(markdownSubstituteTaskMarkerPrefix(.plain("[x] done")), .plain("\u{2611} done"))
        XCTAssertEqual(markdownSubstituteTaskMarkerPrefix(.concat([.plain("[ ] "), .bold(.plain("todo"))])),
                       .concat([.plain("\u{2610} "), .bold(.plain("todo"))]))

        for text: RichText in [.plain("[]byte"), .plain("[X]-axis"), .concat([.plain("[]"), .italic(.plain("Node"))])] {
            XCTAssertEqual(markdownSubstituteTaskMarkerPrefix(text), text)
        }
    }
}
