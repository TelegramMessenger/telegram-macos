import XCTest
import LoomTelegram
import Postbox
import TelegramCore
import TGUIKit
@testable import ChatUI

final class ChatHeaderPanelContentTests: XCTestCase {
    private let legacy = [
        "VerticalParticleListControl (2 x 30, not flipped): up to three items share the height with 2 pt gaps, more are 12 pt tall; index 0 is at the bottom",
        "VerticalParticleListControl: past three items the raster uses 12 pt particles with 2 pt gaps",
        "VerticalParticleListControl: the unselected list and the selected particle are rounded 2 pt capsules (radius 1)",
        "ChatInteractiveContentView: Remote shows the download arrow, Fetching and Paused the cancel ring with progress, Local removes the progress",
        "ChatInteractiveContentView: a click on the photo fetches it when remote and cancels when fetching (ChatAdHeaderView keeps the ad link for the rest of the panel)",
        "ChatSponsoredModel: the modern accessory bar is 3 pt wide, as tall as the box",
    ]

    func testFewParticlesShareTheHeight() {
        let one = ChatPinnedParticlesLayout(count: 1)
        XCTAssertEqual(one.itemHeight, 30, legacy[0])
        XCTAssertEqual(one.listHeight, 30, legacy[0])

        let two = ChatPinnedParticlesLayout(count: 2)
        XCTAssertEqual(two.itemHeight, 14, legacy[0])
        XCTAssertEqual(two.listHeight, 30, legacy[0])

        let three = ChatPinnedParticlesLayout(count: 3)
        XCTAssertEqual(three.itemHeight, 8, legacy[0])
        XCTAssertEqual(three.listHeight, 28, legacy[0])
        XCTAssertEqual(ChatPinnedParticlesLayout(count: 0), one, legacy[0])
    }

    func testManyParticlesKeepTwelvePointRasterHeight() {
        let layout = ChatPinnedParticlesLayout(count: 10)
        XCTAssertEqual(layout.itemHeight, 12, legacy[1])
        XCTAssertEqual(layout.listHeight, 138, legacy[1])
    }

    func testParticleImagesHaveTheLegacySizes() throws {
        let item = NSMakeSize(2, 12)
        let dot = try XCTUnwrap(ChatPinnedParticlesLayout.particle(item, color: .black))
        XCTAssertEqual(CGFloat(dot.width) / System.backingScale, 2, legacy[2])
        XCTAssertEqual(CGFloat(dot.height) / System.backingScale, 12, legacy[2])
        let list = try XCTUnwrap(ChatPinnedParticlesLayout.list(10, itemSize: item, color: .black))
        XCTAssertEqual(CGFloat(list.height) / System.backingScale, 138, legacy[2])
    }

    func testPhotoStatusPreservesTheResourceState() {
        XCTAssertEqual(ChatBotAdPhotoState(.Remote(progress: 0.75)), .remote, legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Fetching(isActive: true, progress: 0.25)), .fetching(0.25), legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Paused(progress: 0.5)), .fetching(0.5), legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Local), .local, legacy[3])
    }

    func testPhotoClickRoutesToFetch() {
        XCTAssertEqual(ChatBotAdTap.route(.openBotAdMedia, hasLink: true, isPremium: false, hasOpaqueId: true), .media, legacy[4])
        XCTAssertEqual(ChatBotAdTap.route(.openBotAdMedia, hasLink: false, isPremium: true, hasOpaqueId: false), .media, legacy[4])
    }

    func testPromoBarImage() throws {
        let line = try XCTUnwrap(ChatPromoContentLayout.line(height: 38, color: .systemBlue))
        XCTAssertEqual(CGFloat(line.width) / System.backingScale, 3, legacy[5])
        XCTAssertEqual(CGFloat(line.height) / System.backingScale, 38, legacy[5])
    }
}
