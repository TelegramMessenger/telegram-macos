import XCTest
@testable import InstantPageRendering

final class InstantPageInlineSpaceTests: XCTestCase {
    func testEmojiSizeAndBaselineInTextAndButtons() {
        func emoji(_ context: InstantPageInlineSpace.EmojiContext) -> InstantPageInlineSpace {
            .emoji(ascender: 13, descender: -4, pointSize: 17, context: context)
        }
        XCTAssertEqual(emoji(.body), .init(width: 21, ascent: 13, descent: -4))
        XCTAssertEqual(emoji(.button), .init(width: 17, ascent: 13, descent: 4))
        XCTAssertEqual(emoji(.buttonWithBodySize), .init(width: 21, ascent: 13, descent: 4))
        XCTAssertEqual(InstantPageInlineSpace.emoji(ascender: 26, descender: -8, pointSize: 34, context: .body).width, 42)
    }

    func testSpacerPreservesImageAndAttachmentDimensions() {
        final class Token {}
        let token = Token()
        for space in [InstantPageInlineSpace(width: 40, ascent: 0, descent: 0), .init(width: 27.5, ascent: 11, descent: 3.5)] {
            let value: Token? = space.metrics { width, ascent, descent in
                XCTAssertEqual(width, space.width)
                XCTAssertEqual(ascent, space.ascent)
                XCTAssertEqual(descent, space.descent)
                return token
            }
            XCTAssertTrue(value === token)
            let missing: Token? = space.metrics { _, _, _ in nil }
            XCTAssertNil(missing)
            let wrongType: Token? = space.metrics { _, _, _ in NSNumber(value: 1) }
            XCTAssertNil(wrongType)
        }
    }
}
