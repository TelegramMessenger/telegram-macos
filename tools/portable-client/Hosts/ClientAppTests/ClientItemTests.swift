@testable import ClientApp
import Postbox
import TelegramCore
import XCTest

final class ClientItemTests: XCTestCase {
    func testOnlySingleColorEmojiFollowEachTextRun() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.chat("Design Review")
        try sample.settle("history") { sample.history?.isLoading == false }
        let history = try XCTUnwrap(sample.history), screen = history.screen, media = try XCTUnwrap(sample.app.main?.media)
        for (id, token) in [(207, ""), (208, "palette.textBubble_incoming"), (209, "palette.textBubble_outgoing"), (210, "palette.linkBubble_incoming")] {
            let message = try XCTUnwrap(history.message(MessageId(peerId: history.peerId, namespace: Namespaces.Message.Cloud, id: Int32(id))))
            let side = message.flags.contains(.Incoming) ? "incoming" : "outgoing"
            let runs = ClientParagraph.read(message, side: side, allowsLinks: true).flatMap(\.runs).filter { !$0.image.isEmpty }
            XCTAssertEqual(runs.count, 4)
            for run in runs {
                var item: ClientItem?
                let glyph = ClientMedia.emojiFallback(run.image) { file in
                    item = media.custom(file, message)
                    return false
                }
                XCTAssertEqual(glyph, run.text)
                let emoji = try XCTUnwrap(item)
                XCTAssertNil(emoji.inlineTint(nil))
                XCTAssertEqual(emoji.inlineTint(screen.ink(run.color)), token.isEmpty ? nil : screen.ink(token))
            }
        }
    }

    func testOnlyTheOriginalStillTakesInlineInkAsItLoads() throws {
        func source(_ id: Int64) -> ClientResource {
            let resource = LocalFileMediaResource(fileId: id)
            return ClientResource(resource: resource, reference: .standalone(resource: resource), type: id == 1 ? .sticker : .image, peerId: nil)
        }
        let original = source(1), preview = source(2), tiny = ClientImage(), picture = ClientImage(), ink = Ink(0, 0, 1)
        var item = ClientItem(kind: .sticker, key: "emoji", size: .zero, still: preview, original: original, isSingleColor: true)
        XCTAssertNil(item.stillFrame(nil, thumbnail: nil, tint: ink))
        let placeholder = try XCTUnwrap(item.stillFrame(nil, thumbnail: tiny, tint: ink))
        XCTAssertTrue(placeholder.image === tiny)
        XCTAssertNil(placeholder.tint)
        XCTAssertNil(try XCTUnwrap(item.stillFrame(picture, thumbnail: tiny, tint: ink)).tint)
        item.still = original
        let loaded = try XCTUnwrap(item.stillFrame(picture, thumbnail: tiny, tint: ink))
        XCTAssertTrue(loaded.image === picture)
        XCTAssertEqual(loaded.tint, ink)
    }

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
