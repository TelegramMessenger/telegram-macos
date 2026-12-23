@testable import ClientApp
import XCTest

final class ClientItemTests: XCTestCase {
    func testInlineEmojiKeepsItsGlyphUntilTheCustomFrameDraws() {
        for glyph in ["💎", "🧑🏽‍💻", "❤️", "🇮🇹", "1️⃣", "two words"] {
            var run = ClientRun(text: glyph, spoiler: true, color: "text")
            run.apply(.CustomEmoji(stickerPack: nil, fileId: 8902), side: "incoming", whole: glyph)
            XCTAssertTrue(run.spoiler)
            XCTAssertEqual(ClientMedia.emojiFallback(run.image) { id in
                XCTAssertEqual(id, 8902)
                return false
            }, glyph == "two words" ? nil : glyph)
            XCTAssertNil(ClientMedia.emojiFallback(run.image) { _ in true })
        }
    }

    func testAPictureKeepsItsShapeInANarrowChat() {
        var picture = ClientItem(kind: .video, key: "", size: CGSize(width: 300, height: 169))
        picture.shrink(to: 480)
        XCTAssertEqual(picture.size, CGSize(width: 300, height: 169))
        picture.shrink(to: 222)
        XCTAssertEqual(picture.size, CGSize(width: 222, height: 125))
        var strip = ClientItem(kind: .photo, key: "", size: CGSize(width: 300, height: 40))
        strip.shrink(to: 150)
        XCTAssertEqual(strip.size, CGSize(width: 150, height: 40))
    }
}
