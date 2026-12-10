import XCTest
import AppKit
import TGUIKit
import LoomCore
@testable import StoriesUI

final class StoryInputKindTests: XCTestCase {
    private func kind(live: Bool = false, bot: Bool = false, channel: Bool = false, supergroup: Bool = false, service: Bool = false, premiumRequired: Bool = false, premium: Bool = false, mine: Bool = false) -> StoryInputKind {
        StoryInputKind.resolve(isLiveStream: live, isBot: bot, isChannel: channel, isSupergroup: supergroup, isService: service, premiumRequired: premiumRequired, isPremium: premium, isMine: mine)
    }

    func testPlainPeerGetsReplyBar() {
        XCTAssertEqual(kind(), .reply)
    }

    func testLiveStreamWinsOverEverything() {
        XCTAssertEqual(kind(live: true, bot: true, channel: true, service: true, mine: true), .liveStream)
    }

    func testBotWinsOverChannelServiceAndOwn() {
        XCTAssertEqual(kind(bot: true, channel: true, service: true, mine: true), .bot)
    }

    func testBroadcastChannelAndSupergroup() {
        XCTAssertEqual(kind(channel: true), .channel)
        XCTAssertEqual(kind(channel: true, supergroup: true), .reply)
    }

    func testServicePeerCannotBeReplied() {
        XCTAssertEqual(kind(service: true, premiumRequired: true, mine: true), .unavailable)
    }

    func testPremiumRequiredOnlyForNonPremiumViewer() {
        XCTAssertEqual(kind(premiumRequired: true), .premiumRequired)
        XCTAssertEqual(kind(premiumRequired: true, premium: true), .reply)
        XCTAssertEqual(kind(premiumRequired: true, mine: true), .premiumRequired)
    }

    func testOwnStoryGetsOwnerBar() {
        XCTAssertEqual(kind(mine: true), .mine)
    }
}

final class StoryInputModelTests: XCTestCase {
    func testStageInsetIsSmallOnlyForBots() {
        XCTAssertEqual(StoryInputKind.bot.reservesStageInset, 50)
        for kind in [StoryInputKind.liveStream, .channel, .reply, .unavailable, .premiumRequired, .mine] {
            XCTAssertEqual(kind.reservesStageInset, 110)
        }
    }

    func testModelPublishesKindAndNoticeSize() {
        var model = StoryInputModel(kind: .premiumRequired)
        model.noticeSize = CGSize(width: 180, height: 38)
        guard case let .record(record) = model.value else { return XCTFail("record expected") }
        XCTAssertEqual(record["kind"], Value.string("premium"))
        guard case let .record(notice)? = record["notice"] else { return XCTFail("notice expected") }
        XCTAssertEqual(notice["w"], Value.double(180))
        XCTAssertEqual(notice["h"], Value.double(38))
    }
}

final class StoryInputSeenAvatarsTests: XCTestCase {
    func testStackWidthFollowsTheLegacyFormula() {
        XCTAssertEqual(StoryInputSeenAvatars.width(count: 1), 24)
        XCTAssertEqual(StoryInputSeenAvatars.width(count: 2), 47)
        XCTAssertEqual(StoryInputSeenAvatars.width(count: 3), 58)
        XCTAssertEqual(StoryInputSeenAvatars.width(count: 4), 69)
    }

    func testComposeNeedsAtLeastOneImage() {
        XCTAssertNil(StoryInputSeenAvatars.compose([]))
    }

    func testMineModelPublishesCountsAvatarsAndIcons() {
        var model = StoryInputModel(kind: .mine)
        model.mine = StoryInputMineModel(hasStory: true, seenCount: 5, reactedCount: 2, avatars: "storyInput:seen:1", avatarsWidth: 58)
        model.icons[.more] = CGSize(width: 18, height: 4)
        guard case let .record(record) = model.value, case let .record(mine)? = record["mine"] else { return XCTFail("mine record expected") }
        XCTAssertEqual(mine["hasStory"], Value.bool(true))
        XCTAssertEqual(mine["seenCount"], Value.int(5))
        XCTAssertEqual(mine["reactedCount"], Value.int(2))
        XCTAssertEqual(mine["avatars"], Value.string("storyInput:seen:1"))
        XCTAssertEqual(mine["avatarsW"], Value.double(58))
        guard case let .record(more)? = mine["more"] else { return XCTFail("icon expected") }
        XCTAssertEqual(more["name"], Value.string("storyInput:icon:more"))
        XCTAssertEqual(more["w"], Value.double(18))
        XCTAssertEqual(more["h"], Value.double(4))
    }

    func testImageStoreServesAndForgetsDynamicImages() {
        let store = StoryInputImageStore()
        let image = generateImage(NSMakeSize(2, 2), contextGenerator: { _, _ in })
        XCTAssertNotNil(image)
        store.set(image!, name: "storyInput:seen:1")
        XCTAssertNotNil(store.image("storyInput:seen:1"))
        store.remove(name: "storyInput:seen:1")
        XCTAssertNil(store.image("storyInput:seen:1"))
    }
}

final class StoryInputChannelModelTests: XCTestCase {
    func testIconsAreInstalledPerKind() {
        XCTAssertEqual(Set(StoryInputIcon.icons(for: .mine)), [.more, .delete, .likeCount])
        XCTAssertTrue(StoryInputIcon.icons(for: .channel).contains(.viewers))
        for kind in [StoryInputKind.channel, .reply] {
            XCTAssertTrue(Set(StoryInputIcon.reactionIcons).isSubset(of: Set(StoryInputIcon.icons(for: kind))))
        }
        XCTAssertTrue(StoryInputIcon.icons(for: .unavailable).isEmpty)
    }

    func testChannelModelPublishesRawCountsInputModeAndReaction() {
        var model = StoryInputModel(kind: .channel)
        model.channel = StoryInputChannelModel(hasStory: true, seenCount: 1200, reactedCount: 4, forwardCount: 2, sharable: true, hasOwnReaction: true, hasReaction: true, wideInput: true, emojiState: 0)
        model.icons[.emoji] = CGSize(width: 22, height: 22)
        model.icons[.emojiPressed] = CGSize(width: 22, height: 22)
        guard case let .record(record) = model.value, case let .record(channel)? = record["channel"] else { return XCTFail("channel record expected") }
        XCTAssertEqual(channel["hasStory"], Value.bool(true))
        XCTAssertEqual(channel["seenCount"], Value.int(1200))
        XCTAssertEqual(channel["reactedCount"], Value.int(4))
        XCTAssertEqual(channel["forwardCount"], Value.int(2))
        XCTAssertEqual(channel["sharable"], Value.bool(true))
        XCTAssertEqual(channel["hasOwnReaction"], Value.bool(true))
        XCTAssertEqual(channel["hasReaction"], Value.bool(true))
        XCTAssertEqual(channel["wideInput"], Value.bool(true))
        XCTAssertEqual(channel["emojiState"], Value.int(0))
        guard case let .record(icons)? = record["reactionIcons"],
              case let .record(like)? = icons["emoji"],
              case let .record(pressed)? = icons["emojiPressed"] else { return XCTFail("icons expected") }
        XCTAssertEqual(like["name"], Value.string("storyInput:icon:emoji"))
        XCTAssertEqual(pressed["name"], Value.string("storyInput:icon:emojiPressed"))
    }
}

final class StoryInputGeometryTests: XCTestCase {
    func testHostKeepsItsBottomEdgeWhileTheBarGrowsThreeLines() {
        let single = StoryInputGeometry.reply(bar: CGSize(width: 326, height: 50), actionWidth: 46, fieldHeight: 50).shifted(by: StoryInputGeometry.top(barHeight: 50))
        let tall = StoryInputGeometry.reply(bar: CGSize(width: 326, height: 102), actionWidth: 46, fieldHeight: 102).shifted(by: StoryInputGeometry.top(barHeight: 102))
        XCTAssertEqual(StoryInputGeometry.hostFrame(bottom: 600, width: 326).maxY, 600)
        XCTAssertEqual(single.attach, tall.attach)
        XCTAssertEqual(single.action, tall.action)
        XCTAssertEqual(single.like, tall.like)
        XCTAssertEqual(single.field.maxY, tall.field.maxY)
        XCTAssertEqual(single.field.maxY, StoryInputGeometry.hostHeight)
        XCTAssertEqual(tall.field.height - single.field.height, 52)
    }

    func testReplyFieldGrowsFromTheLegacySingleLineBar() {
        let single = StoryInputGeometry.replyField(measuredHeight: 20, width: 176, singleLine: true, minHeight: 34, maxHeight: 200)
        XCTAssertEqual(single.size, CGSize(width: 176, height: 50))
        XCTAssertEqual(single.textHeight, 26)
        let short = StoryInputGeometry.replyField(measuredHeight: 20, width: 176, singleLine: false, minHeight: 34, maxHeight: 200)
        XCTAssertEqual(short.size.height, 50)
        let tall = StoryInputGeometry.replyField(measuredHeight: 120, width: 176, singleLine: false, minHeight: 34, maxHeight: 200)
        XCTAssertEqual(tall.size.height, 136)
        XCTAssertEqual(tall.textHeight, 120)
        let capped = StoryInputGeometry.replyField(measuredHeight: 500, width: 176, singleLine: false, minHeight: 34, maxHeight: 200)
        XCTAssertEqual(capped.size.height, 216)
    }

    func testLiveFieldUsesItsOwnSingleLineAndPadding() {
        XCTAssertEqual(StoryInputGeometry.liveField(measuredHeight: 20, width: 150, singleLine: true, minHeight: 34, maxHeight: 200).size.height, 40)
        XCTAssertEqual(StoryInputGeometry.liveField(measuredHeight: 120, width: 150, singleLine: false, minHeight: 34, maxHeight: 200).size.height, 126)
    }

    func testReplyFramesAnchorToTheBottomEdge() {
        let frames = StoryInputGeometry.reply(bar: CGSize(width: 326, height: 136), actionWidth: 46, fieldHeight: 136)
        XCTAssertEqual(frames.attach, CGRect(x: 0, y: 86, width: 50, height: 50))
        XCTAssertEqual(frames.action, CGRect(x: 280, y: 86, width: 46, height: 50))
        XCTAssertEqual(frames.like, CGRect(x: 230, y: 86, width: 50, height: 50))
        XCTAssertEqual(frames.field, CGRect(x: 50, y: 0, width: 176, height: 136))
    }

    func testLiveFieldWidthSubtractsEveryVisiblePart() {
        XCTAssertEqual(StoryInputGeometry.liveFieldWidth(bar: 326, toggleVisible: true, likeWidth: 46, actionWidth: 46, sendAsWidth: 40), 326 - 50 - 46 - 46 - 10 - 40)
        XCTAssertEqual(StoryInputGeometry.liveFieldWidth(bar: 326, toggleVisible: false, likeWidth: nil, actionWidth: 46, sendAsWidth: nil), 326 - 46 - 10)
    }

    func testLiveFramesFollowTheLegacyContainerOffsets() {
        let withSendAs = StoryInputGeometry.live(bar: CGSize(width: 326, height: 40), fieldSize: CGSize(width: 150, height: 40), toggleVisible: true, likeWidth: 46, actionWidth: 46, sendAs: CGSize(width: 40, height: 40))
        XCTAssertEqual(withSendAs.toggle, CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertEqual(withSendAs.container, CGRect(x: 50, y: 0, width: 236, height: 40))
        XCTAssertEqual(withSendAs.sendAs, CGRect(x: 50, y: 0, width: 40, height: 40))
        XCTAssertEqual(withSendAs.field.minX, 90)
        XCTAssertEqual(withSendAs.like, CGRect(x: 240, y: 0, width: 46, height: 40))
        XCTAssertEqual(withSendAs.action, CGRect(x: 280, y: 0, width: 46, height: 40))
        let bare = StoryInputGeometry.live(bar: CGSize(width: 326, height: 40), fieldSize: CGSize(width: 200, height: 40), toggleVisible: false, likeWidth: nil, actionWidth: 46, sendAs: nil)
        XCTAssertEqual(bare.container, CGRect(x: 0, y: 0, width: 200, height: 40))
        XCTAssertEqual(bare.field.minX, 10)
        XCTAssertNil(bare.like)
        XCTAssertNil(bare.sendAs)
    }

    func testPaidCapsuleKeepsAFortyPointMinimum() {
        XCTAssertEqual(StoryInputGeometry.paidWidth(starWidth: 10, textWidth: 6), 40)
        XCTAssertEqual(StoryInputGeometry.paidWidth(starWidth: 12, textWidth: 30), 12 + 4 + 30 + 16)
    }

    func testActionStateKeysAndIcons() {
        XCTAssertEqual(StoryInputActionState.empty(isVoice: true).key, "empty.voice")
        XCTAssertEqual(StoryInputActionState.empty(isVoice: false).icon?.normal, .videoMessage)
        XCTAssertEqual(StoryInputActionState.text.icon?.pressed, .sendPressed)
        XCTAssertEqual(StoryInputActionState.share.icon?.normal, .share)
        XCTAssertNil(StoryInputActionState.paid(5).icon)
        XCTAssertNil(StoryInputActionState.starReactions(3, true, nil).icon)
        XCTAssertNotEqual(StoryInputActionState.starReactions(3, true, nil).key, StoryInputActionState.starReactions(3, false, nil).key)
    }

    func testColorsSerializeAsEightDigitHex() {
        XCTAssertEqual(NSColor(0xff0000, 1).storyInputHex, "#ff0000ff")
        XCTAssertEqual(NSColor(0x000000, 0.6).storyInputHex, "#00000099")
    }

    func testIconsAreInstalledForReplyAndLiveBars() {
        XCTAssertTrue(StoryInputIcon.icons(for: .reply).contains(.attach))
        XCTAssertTrue(StoryInputIcon.icons(for: .reply).contains(.send))
        XCTAssertTrue(StoryInputIcon.icons(for: .liveStream).contains(.toggleRevealUnread))
    }

    func testBarPublishesReadinessAlongsideItsKind() {
        var model = StoryInputModel(kind: .reply)
        model.isReady = false
        guard case let .record(record) = model.value else { return XCTFail("record expected") }
        XCTAssertEqual(record["kind"], Value.string("reply"))
        XCTAssertEqual(record["ready"], Value.bool(false))
        model.isReady = true
        guard case let .record(ready) = model.value else { return XCTFail("record expected") }
        XCTAssertEqual(ready["kind"], Value.string("reply"))
        XCTAssertEqual(ready["ready"], Value.bool(true))
    }
}
