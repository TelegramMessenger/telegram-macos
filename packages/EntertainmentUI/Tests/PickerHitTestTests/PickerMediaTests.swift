import PickerHitTest
import XCTest

final class PickerMediaTests: XCTestCase {
    func testGridSourcesAndPinnedSelection() {
        typealias Source = StickerGridSource<String, Int, Bool>
        var requests = [String]()
        func media(_ key: String) -> Source? {
            Source.media(key, categories: ["42": 7]) { kind, section, id in
                requests.append([kind, section, id].joined(separator: "/"))
                return (kind == "c" ? "cell" : nil, kind == "t" ? 3 : nil, true)
            }
        }
        let key = stickerCellPrefix + "saved:9"
        XCTAssertNil(media("other:c:saved:9"))
        XCTAssertNil(media(stickerCellPrefix + "saved"))
        guard case .category(7)? = media("stickerPanel:g:42:1"),
              case .file("menu")? = Source.action(key, menu: (key, .file("menu")), visible: "live", media: media(key)),
              case .file("live")? = Source.action(key, menu: ("other", .file("menu")), visible: "live", media: media(key)),
              case .file("cell")? = Source.action(key, menu: nil, visible: nil, media: media(key)),
              case .emoji(3)? = media("stickerPanel:t:pack:5") else { return XCTFail() }
        XCTAssertEqual(requests, ["c/saved/9", "t/pack/5"])
    }

    func testPlaybackUsesAttachmentAndVisibilityRows() throws {
        XCTAssertNil(StickerPlayback(animation: "loop", attached: [[false], [true]]))
        let plan = try XCTUnwrap(StickerPlayback(animation: "once", attached: [[false, false], [false, true]]))
        XCTAssertFalse(plan.allows(windowAttached: false, visible: true))
        XCTAssertFalse(plan.allows(windowAttached: true, visible: false))
        XCTAssertTrue(plan.allows(windowAttached: true, visible: true))
    }

    func testPressPreviewUsesPlayerTableAndPackPolicy() throws {
        typealias Plan = PickerPreviewPlan<Int>
        var players = (0..<32).map(Optional.some)
        players[0] = nil
        let grid = try XCTUnwrap(Plan(reference: .stickerPack, requiresPack: false, cellAnchor: true, players: players))
        let emoji = try XCTUnwrap(Plan(reference: .emojiOrStickerPack, requiresPack: true, cellAnchor: false, players: players))
        let gif = try XCTUnwrap(Plan(reference: .savedGif, requiresPack: false, cellAnchor: false, players: players))
        func target(_ plan: Plan, _ flags: Int, emojiPack: Int? = 1, stickerPack: Int? = 2) -> (player: Int, pack: Int?)? {
            plan.target(videoSticker: flags & 1 != 0, webm: flags & 2 != 0, animated: flags & 4 != 0,
                        customEmoji: flags & 8 != 0, staticSticker: flags & 16 != 0, emojiPack: emojiPack, stickerPack: stickerPack)
        }
        XCTAssertNil(target(grid, 0))
        for flags in 1..<32 { XCTAssertEqual(target(grid, flags)?.player, flags) }
        XCTAssertEqual(target(grid, 16)?.pack, 2)
        XCTAssertEqual(target(emoji, 8)?.pack, 1)
        XCTAssertEqual(target(emoji, 8, emojiPack: nil)?.pack, 2)
        XCTAssertNil(target(emoji, 8, emojiPack: nil, stickerPack: nil))
        XCTAssertNil(try XCTUnwrap(target(gif, 1)).pack)
    }
}
