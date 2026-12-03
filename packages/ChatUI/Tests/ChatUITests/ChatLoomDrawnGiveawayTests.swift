import AppKit
import XCTest
import LocalAnimations
import Postbox
import TelegramCore
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnGiveawayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testCenteringRoundsLikeTGUIKitCenterX() {
        XCTAssertEqual(ChatLoomDrawnGiveaway.centered(200, 90), 55)
        XCTAssertEqual(ChatLoomDrawnGiveaway.centered(201, 90), 56)
        XCTAssertEqual(ChatLoomDrawnGiveaway.centered(90, 90), 0)
    }

    func testBadgeSitsFivePointsBelowTheStickerBottom() {
        let sticker = CGRect(x: 105, y: 10, width: 90, height: 90)
        let origin = ChatLoomDrawnGiveaway.badgeOrigin(stickerFrame: sticker, badgeSize: NSMakeSize(40, 20), containerWidth: 300, originX: 50)
        XCTAssertEqual(origin, CGPoint(x: 180, y: 85))
    }

    func testChannelChipPlacesTheAvatarAndTitleLikeGiveawayChannelView() {
        let parts = ChatLoomDrawnGiveaway.channelParts(CGRect(x: 30, y: 200, width: 120, height: 20), textHeight: 16)
        XCTAssertEqual(parts.avatar, CGRect(x: 31, y: 201, width: 18, height: 18))
        XCTAssertEqual(parts.text, CGPoint(x: 54, y: 202))
    }

    func testButtonTitleCentersHorizontallyAndFloorsVertically() {
        let origin = ChatLoomDrawnGiveaway.buttonTextOrigin(CGRect(x: 10, y: 100, width: 200, height: 30), textSize: NSMakeSize(81, 17))
        XCTAssertEqual(origin, CGPoint(x: 10 + 60, y: 106))
    }

    func testPrizeSeparatorLinesMirrorTheLegacyDrawCall() {
        let lines = ChatLoomDrawnGiveaway.prizeLines(withFrame: CGRect(x: 80, y: 20, width: 40, height: 16))
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], NSMakeRect(0, 28, 75, .borderSize))
        XCTAssertEqual(lines[1], NSMakeRect(125, 28, 70, .borderSize))
    }

    func testGiftContainerIsFocusedInTheRowWithTwentyPointsOfSidePadding() {
        let frame = ChatLoomDrawnGiveaway.giftContainer(rowWidth: 600, rowHeight: 205, contentSize: NSMakeSize(200, 200))
        XCTAssertEqual(frame, CGRect(x: 190, y: 3, width: 220, height: 200))
    }

    func testGiftActionSizeAddsTheSizeToFitAddition() {
        XCTAssertEqual(ChatLoomDrawnGiveaway.giftActionSize(NSMakeSize(90, 17)), NSMakeSize(110, 27))
    }

    func testBadgeTextMatchesThePrizeKind() {
        XCTAssertEqual(ChatLoomDrawnGiveaway.badgeText(premium: true, value: 10), "X10")
        XCTAssertEqual(ChatLoomDrawnGiveaway.badgeText(premium: false, value: 2500), "2500")
    }

    func testBadgeImagesAreCachedByContent() {
        let first = ChatLoomDrawnGiveaway.badgeImage(text: "X10", fill: .blue, under: .white, around: .white, size: NSMakeSize(40, 20), scale: 2)
        let second = ChatLoomDrawnGiveaway.badgeImage(text: "X10", fill: .blue, under: .white, around: .white, size: NSMakeSize(40, 20), scale: 2)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
        XCTAssertEqual(first?.width, 80)
        XCTAssertNil(ChatLoomDrawnGiveaway.badgeImage(text: "X1", fill: .blue, under: .white, around: .white, size: .zero, scale: 2))
    }

    func testStickerMediaArgumentRoundTripsTheLocalAnimation() {
        XCTAssertEqual(LocalAnimatedSticker(rawValue: LocalAnimatedSticker.premium_gift_6.rawValue), .premium_gift_6)
        XCTAssertNil(LocalAnimatedSticker(rawValue: "not-a-sticker"))
    }

    func testCorpusCyclesEveryGiveawayKind() {
        let chat = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
        let kinds = (0 ..< 4).map { ChatLoomDrawnGiveaway.corpusMedia(Int32($0), chat: chat).first }
        XCTAssertTrue(kinds[0] is TelegramMediaGiveaway)
        XCTAssertTrue(kinds[1] is TelegramMediaGiveaway)
        XCTAssertTrue(kinds[2] is TelegramMediaGiveawayResults)
        XCTAssertTrue(kinds[3] is TelegramMediaAction)
        XCTAssertEqual((kinds[1] as? TelegramMediaGiveaway)?.prizeDescription, "Lab mugs")
    }

    func testGiveawayFamilyIsPartOfTheRichDefaultSet() {
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.giveaway))
        XCTAssertTrue(ChatLoomBubbleFamilies(list: "giveaway").contains(.giveaway))
        XCTAssertFalse(ChatLoomBubbleFamilies(list: "poll").contains(.giveaway))
    }
}
