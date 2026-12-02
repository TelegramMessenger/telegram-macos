import XCTest
import LoomTelegram
import Postbox
import TelegramCore
import TGUIKit
@testable import ChatUI

final class ChatHeaderPanelContentTests: XCTestCase {
    private let legacy = [
        "VerticalParticleListControl (2 x 30, not flipped): up to three items share the height with 2 pt gaps, more are 12 pt tall; index 0 is at the bottom",
        "VerticalParticleListControl: past three items the list scrolls so the selected item is centred, clamped to the first and last items",
        "VerticalParticleListControl: the unselected list and the selected particle are rounded 2 pt capsules (radius 1)",
        "ChatInteractiveContentView: Remote shows the download arrow, Fetching and Paused the cancel ring with progress, Local removes the progress",
        "ChatInteractiveContentView: a click on the photo fetches it when remote and cancels when fetching (ChatAdHeaderView keeps the ad link for the rest of the panel)",
        "ChatSponsoredModel: the modern accessory bar is 3 pt wide, as tall as the box",
    ]

    func testFewParticlesShareTheHeight() {
        let one = ChatPinnedParticlesLayout(count: 1, selectedIndex: 0)
        XCTAssertEqual(one.itemHeight, 30, legacy[0])
        XCTAssertEqual(one.listY, 0, legacy[0])
        XCTAssertEqual(one.dotY, 0, legacy[0])

        let twoFirst = ChatPinnedParticlesLayout(count: 2, selectedIndex: 0)
        XCTAssertEqual(twoFirst.itemHeight, 14, legacy[0])
        XCTAssertEqual(twoFirst.listHeight, 30, legacy[0])
        XCTAssertEqual(twoFirst.dotY, 16, legacy[0])
        XCTAssertEqual(ChatPinnedParticlesLayout(count: 2, selectedIndex: 1).dotY, 0, legacy[0])

        let three = ChatPinnedParticlesLayout(count: 3, selectedIndex: 0)
        XCTAssertEqual(three.itemHeight, 8, legacy[0])
        XCTAssertEqual(three.listHeight, 28, legacy[0])
        XCTAssertEqual(three.listY, 2, legacy[0])
        XCTAssertEqual(three.dotY, 22, legacy[0])
        XCTAssertEqual(ChatPinnedParticlesLayout(count: 3, selectedIndex: 2).dotY, 2, legacy[0])
        XCTAssertEqual(ChatPinnedParticlesLayout(count: 0, selectedIndex: 0), one, legacy[0])
    }

    func testManyParticlesScrollAroundTheSelection() {
        let first = ChatPinnedParticlesLayout(count: 10, selectedIndex: 0)
        XCTAssertEqual(first.itemHeight, 12, legacy[1])
        XCTAssertEqual(first.listHeight, 138, legacy[1])
        XCTAssertEqual(first.listY, -108, legacy[1])
        XCTAssertEqual(first.dotY, 18, legacy[1])

        let middle = ChatPinnedParticlesLayout(count: 10, selectedIndex: 5)
        XCTAssertEqual(middle.listY, -47, legacy[1])
        XCTAssertEqual(middle.dotY, 9, legacy[1])
        XCTAssertEqual(middle.listY + middle.listHeight - (5 * 14 + 12), middle.dotY, legacy[1])

        let last = ChatPinnedParticlesLayout(count: 10, selectedIndex: 9)
        XCTAssertEqual(last.listY, 0, legacy[1])
        XCTAssertEqual(last.dotY, 0, legacy[1])
    }

    func testParticleImagesHaveTheLegacySizes() throws {
        let item = NSMakeSize(2, 12)
        let dot = try XCTUnwrap(ChatPinnedParticlesLayout.particle(item, color: .black))
        XCTAssertEqual(CGFloat(dot.width) / System.backingScale, 2, legacy[2])
        XCTAssertEqual(CGFloat(dot.height) / System.backingScale, 12, legacy[2])
        let list = try XCTUnwrap(ChatPinnedParticlesLayout.list(10, itemSize: item, color: .black))
        XCTAssertEqual(CGFloat(list.height) / System.backingScale, 138, legacy[2])
    }

    func testPhotoStatusMapsToTheRadialProgress() {
        XCTAssertEqual(ChatBotAdPhotoState(.Remote(progress: 0)).progress, "remote", legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Fetching(isActive: true, progress: 0.25)), .fetching(0.25), legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Paused(progress: 0.5)).progress, "fetching", legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Paused(progress: 0.5)).value, 0.5, legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState(.Local).progress, "", legacy[3])
        XCTAssertEqual(ChatBotAdPhotoState.none.progress, "", legacy[3])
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
