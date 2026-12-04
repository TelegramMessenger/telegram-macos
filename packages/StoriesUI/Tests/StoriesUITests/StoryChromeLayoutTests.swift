import XCTest
import Cocoa
import LoomCore
import TelegramCore
@testable import StoriesUI

final class StoryChromeProgressTests: XCTestCase {
    func testPlayingStatusStartsTheClockAndStreamsFillTheBar() {
        var progress = StoryChromeProgress()
        progress.initialize(count: 4)
        progress.apply(index: 2, seekable: true, duration: 10, playback: .playing(timestamp: 4, generation: 100, rate: 1, seek: 7))
        XCTAssertEqual(progress.count, 4)
        XCTAssertEqual(progress.selected, 2)
        XCTAssertTrue(progress.seekable)
        XCTAssertEqual(progress.value, 0.4, accuracy: 0.0001)
        XCTAssertEqual(progress.clock, StoryChromeProgress.Clock(duration: 10, begin: 100, offset: 4, speed: 1, seek: 7))

        progress.apply(index: 2, seekable: true, duration: 10, playback: .position(5))
        XCTAssertEqual(progress.value, 0.5, accuracy: 0.0001)
        XCTAssertNil(progress.clock)

        progress.apply(index: 2, seekable: false, duration: 10, playback: .position(nil))
        XCTAssertEqual(progress.value, 0)
        XCTAssertFalse(progress.seekable)

        progress.apply(index: 2, seekable: false, duration: 10, playback: .stream)
        XCTAssertEqual(progress.value, 1)
        XCTAssertNil(progress.clock)
    }

    func testZeroDurationAndOvershootClampLikeLegacy() {
        XCTAssertEqual(StoryChromeProgress.fraction(3, duration: 0), 1)
        XCTAssertEqual(StoryChromeProgress.fraction(30, duration: 10), 1)
        XCTAssertEqual(StoryChromeProgress.fraction(-2, duration: 10), 0)
    }

    func testInitializeResetsTheFillButKeepsTheSelection() {
        var progress = StoryChromeProgress()
        progress.apply(index: 1, seekable: true, duration: 5, playback: .playing(timestamp: 2, generation: 50, rate: 1, seek: 1))
        progress.initialize(count: 9)
        XCTAssertEqual(progress.count, 9)
        XCTAssertEqual(progress.selected, 1)
        XCTAssertEqual(progress.value, 0)
        XCTAssertNil(progress.clock)
    }

    func testClockContinuationKeepsARunWithinTheLegacyDriftTolerance() {
        let running = StoryChromeProgress.Clock(duration: 10, begin: 100, offset: 2, speed: 1, seek: 1)
        let ticked = StoryChromeProgress.Clock(duration: 10, begin: 101, offset: 3.1, speed: 1, seek: 1)
        let drifted = StoryChromeProgress.Clock(duration: 10, begin: 101, offset: 3.5, speed: 1, seek: 1)
        let seeked = StoryChromeProgress.Clock(duration: 10, begin: 101, offset: 3, speed: 1, seek: 2)
        let faster = StoryChromeProgress.Clock(duration: 10, begin: 101, offset: 3, speed: 2, seek: 1)
        XCTAssertTrue(ticked.continues(running, at: 105))
        XCTAssertFalse(drifted.continues(running, at: 105))
        XCTAssertFalse(seeked.continues(running, at: 105))
        XCTAssertFalse(faster.continues(running, at: 105))
    }

    func testBarAndClockRecordsCarryTheDocumentSlots() {
        var progress = StoryChromeProgress()
        progress.initialize(count: 3)
        progress.apply(index: 1, seekable: true, duration: 6, playback: .playing(timestamp: 3, generation: 20, rate: 1.5, seek: 4))
        let bar: [String: Value] = [
            "count": Value.int(3),
            "selected": Value.int(1),
            "seekable": Value.bool(true),
            "value": Value.double(0.5),
        ]
        let clock: [String: Value] = [
            "duration": Value.double(6),
            "begin": Value.double(20),
            "offset": Value.double(3),
            "speed": Value.double(1.5),
            "seek": Value.int(4),
        ]
        let expectedBar: Value = Value.record(bar)
        let expectedClock: Value = Value.record(clock)
        XCTAssertEqual(progress.bar, expectedBar)
        XCTAssertEqual(progress.clock?.value, expectedClock)
    }
}

final class StoryChromeHeaderLayoutTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StoriesTestTheme.install()
    }

    private func content(isBot: Bool = false, isLive: Bool = false, repost: Bool = false, repostAvatar: Bool = false, author: Bool = false, more: Bool = true, muted: Bool = true, privacy: StoryChromeHeaderContent.Privacy? = nil) -> StoryChromeHeaderContent {
        var repostValue: StoryChromeHeaderContent.Repost?
        if repost {
            let avatar: String? = repostAvatar ? "peer:2" : nil
            repostValue = StoryChromeHeaderContent.Repost(avatar: avatar)
        }
        var authorValue: StoryChromeHeaderContent.Author?
        if author {
            authorValue = StoryChromeHeaderContent.Author(avatar: "peer:3", name: NSAttributedString(string: "Bob"))
        }
        return StoryChromeHeaderContent(
            avatar: "peer:1",
            title: NSAttributedString(string: "Alice"),
            date: NSAttributedString(string: "5 minutes ago"),
            accessibilityTitle: "Alice",
            isBot: isBot,
            isLive: isLive,
            ringColor: "",
            repost: repostValue,
            author: authorValue,
            dateTargetPeerId: nil,
            dateLabel: "",
            hasMore: more,
            hasMuted: muted,
            privacy: privacy
        )
    }

    private func makeSizes() -> StoryChromeHeaderSizes {
        var sizes = StoryChromeHeaderSizes()
        sizes.title = CGSize(width: 120, height: 17)
        sizes.date = CGSize(width: 80, height: 13)
        sizes.authorName = CGSize(width: 40, height: 13)
        sizes.repostIcon = CGSize(width: 12, height: 12)
        sizes.live = CGSize(width: 30, height: 11)
        return sizes
    }

    func testButtonsStackFromTheTrailingEdgeLikeLegacy() {
        let layout = StoryChromeHeaderLayout.make(width: 360, content: content(privacy: .closeFriends), sizes: makeSizes())
        XCTAssertEqual(layout.more, CGRect(x: 331, y: 20, width: 24, height: 24))
        XCTAssertEqual(layout.privacy, CGRect(x: 302, y: 20, width: 24, height: 24))
        XCTAssertEqual(layout.muted, CGRect(x: 273, y: 20, width: 24, height: 24))
    }

    func testHiddenButtonsLeaveNoGap() {
        let layout = StoryChromeHeaderLayout.make(width: 360, content: content(more: false, muted: true), sizes: makeSizes())
        XCTAssertEqual(layout.more, CGRect.zero)
        XCTAssertEqual(layout.privacy, CGRect.zero)
        XCTAssertEqual(layout.muted, CGRect(x: 331, y: 20, width: 24, height: 24))
    }

    func testAuthorButtonCoversAvatarAndBothLabels() {
        let layout = StoryChromeHeaderLayout.make(width: 360, content: content(), sizes: makeSizes())
        let authorWidth: CGFloat = 242
        XCTAssertEqual(layout.author, CGRect(x: 12, y: 16, width: authorWidth, height: 32))
        XCTAssertEqual(layout.title, CGPoint(x: 42, y: 0))
        XCTAssertEqual(layout.dateContainer, CGRect(x: 42, y: 19, width: 80, height: 13))
        XCTAssertEqual(layout.date, CGPoint(x: 0, y: 0))
    }

    func testBotsCenterTheTitleBesideTheAvatar() {
        let layout = StoryChromeHeaderLayout.make(width: 360, content: content(isBot: true), sizes: makeSizes())
        XCTAssertEqual(layout.title, CGPoint(x: 42, y: 8))
    }

    func testRepostLiveAndAuthorWidenTheDateRowAndShiftTheDate() {
        let sizes = makeSizes()
        let repost = StoryChromeHeaderLayout.make(width: 360, content: content(repost: true, repostAvatar: true), sizes: sizes)
        let repostRect = CGRect(x: 0, y: -2, width: 27, height: 16)
        let repostContainerWidth: CGFloat = 110
        XCTAssertEqual(repost.repost, repostRect)
        XCTAssertEqual(repost.repostAvatar, CGPoint(x: 15, y: 2))
        XCTAssertEqual(repost.dateContainer.width, repostContainerWidth)
        XCTAssertEqual(repost.date.x, 30)

        let plain = StoryChromeHeaderLayout.make(width: 360, content: content(repost: true), sizes: sizes)
        XCTAssertEqual(plain.repost.width, 12)
        XCTAssertEqual(plain.date.x, 15)

        let live = StoryChromeHeaderLayout.make(width: 360, content: content(isLive: true, repost: true, author: true), sizes: sizes)
        let liveRect = CGRect(x: 0, y: 2, width: 30, height: 11)
        let authorRect = CGRect(x: 0, y: -2, width: 55, height: 16)
        let liveContainerWidth: CGFloat = 186
        XCTAssertEqual(live.live, liveRect)
        XCTAssertEqual(live.date.x, 33)
        XCTAssertEqual(live.authorView, authorRect)
        XCTAssertEqual(live.authorName, CGPoint(x: 15, y: 2))
        XCTAssertEqual(live.dateContainer.width, liveContainerWidth)
    }

    func testTextWidthSubtractsEveryVisibleAccessory() {
        let base: CGFloat = 284
        let plain = StoryChromeHeaderLayout.textWidth(width: 360, content: content(more: false, muted: false), authorNameWidth: 0)
        XCTAssertEqual(plain, base)
        let privacy = StoryChromeHeaderLayout.textWidth(width: 360, content: content(privacy: .contacts), authorNameWidth: 0)
        XCTAssertEqual(privacy, base - 60)
        let repost = StoryChromeHeaderLayout.textWidth(width: 360, content: content(repost: true, repostAvatar: true, more: false, muted: false), authorNameWidth: 0)
        XCTAssertEqual(repost, base - 30)
        let author = StoryChromeHeaderLayout.textWidth(width: 360, content: content(author: true, more: false, muted: false), authorNameWidth: 40)
        XCTAssertEqual(author, base - 58)
    }

    func testRecordCarriesEveryRectTheDocumentPlaces() {
        let value = content(privacy: .closeFriends)
        let layout = StoryChromeHeaderLayout.make(width: 360, content: value, sizes: makeSizes())
        let empty: Value = .list([])
        let record = StoryChromeHeaderRecord.make(content: value, layout: layout, animated: true, titleSpans: empty, dateSpans: empty, nameSpans: empty)
        guard case let .record(fields) = record, case let .record(more)? = fields["more"], case let .record(author)? = fields["author"] else {
            return XCTFail("The header record has no rectangles")
        }
        XCTAssertEqual(fields["visible"], Value.bool(true))
        XCTAssertEqual(fields["animated"], Value.bool(true))
        XCTAssertEqual(more["x"], Value.double(331))
        XCTAssertEqual(more["y"], Value.double(20))
        XCTAssertEqual(more["on"], Value.bool(true))
        XCTAssertEqual(author["w"], Value.double(242))
        XCTAssertEqual(author["label"], Value.string("Alice"))
        XCTAssertEqual(author["value"], Value.string("5 minutes ago"))
    }
}

final class StoryChromeAreaGeometryTests: XCTestCase {
    private func coordinates(x: Double = 50, y: Double = 50, width: Double = 20, height: Double = 10, rotation: Double = 0, cornerRadius: Double? = nil) -> MediaArea.Coordinates {
        MediaArea.Coordinates(x: x, y: y, width: width, height: height, rotation: rotation, cornerRadius: cornerRadius)
    }

    func testRectIsCenteredOnThePercentCoordinatesLikeTheLegacyMediaRect() {
        let rect = StoryChromeAreaGeometry.rect(coordinates(), in: CGSize(width: 360, height: 640))
        XCTAssertEqual(rect, CGRect(x: 144, y: 288, width: 72, height: 64))
    }

    func testCoverExtendsTheReactionByTheLegacyInsets() {
        let cover = StoryChromeAreaGeometry.cover(CGSize(width: 70, height: 70))
        XCTAssertEqual(cover.minX, -3.5, accuracy: 0.0001)
        XCTAssertEqual(cover.minY, -5.6, accuracy: 0.0001)
        XCTAssertEqual(cover.width, 74.9, accuracy: 0.0001)
        XCTAssertEqual(cover.height, 76.3, accuracy: 0.0001)
    }

    func testStickerMovesUpWhenACounterIsShown() {
        let size = CGSize(width: 70, height: 70)
        let side: CGFloat = 45
        let half: CGFloat = 22.5
        let plain = StoryChromeAreaGeometry.sticker(size, hasCounter: false)
        let plainX: CGFloat = 70 * 0.49 - half
        let plainY: CGFloat = 70 * 0.47 - half
        XCTAssertEqual(plain.width, side)
        XCTAssertEqual(plain.minX, plainX, accuracy: 0.0001)
        XCTAssertEqual(plain.minY, plainY, accuracy: 0.0001)
        let counted = StoryChromeAreaGeometry.sticker(size, hasCounter: true)
        let countedY: CGFloat = 70 * 0.42 - half
        XCTAssertEqual(counted.minY, countedY, accuracy: 0.0001)
    }

    func testCounterFontScalesWithTheAreaAndIsClamped() {
        let small = StoryChromeAreaGeometry.counterFontSize(CGSize(width: 70, height: 70))
        XCTAssertEqual(small, 8.5, accuracy: 0.0001)
        let large = StoryChromeAreaGeometry.counterFontSize(CGSize(width: 700, height: 70))
        let clamped: CGFloat = 30.6
        XCTAssertEqual(large, clamped, accuracy: 0.0001)
    }

    func testWeatherRadiusUsesTheCoordinateOrTheLegacyFraction() {
        let size = CGSize(width: 120, height: 40)
        let fallback = StoryChromeAreaGeometry.weatherRadius(coordinates(), size: size)
        XCTAssertEqual(fallback, 6.8, accuracy: 0.0001)
        let explicit = StoryChromeAreaGeometry.weatherRadius(coordinates(cornerRadius: 10), size: size)
        XCTAssertEqual(explicit, 12, accuracy: 0.0001)
        let capped = StoryChromeAreaGeometry.weatherRadius(coordinates(cornerRadius: 90), size: size)
        XCTAssertEqual(capped, 20, accuracy: 0.0001)
    }

    func testWeatherEmojiSitsAtTheLegacyFraction() {
        let emoji = StoryChromeAreaGeometry.emoji(CGSize(width: 120, height: 40))
        let expectedX: CGFloat = 40 * 0.558 - 14
        XCTAssertEqual(emoji.width, 28)
        XCTAssertEqual(emoji.minX, expectedX, accuracy: 0.0001)
        XCTAssertEqual(emoji.minY, 6)
    }

    func testReactionRecordCarriesPlacementFlipAndCounterName() {
        let area = StoryChromeReactionArea(coordinates: coordinates(rotation: 15), reaction: .builtin("👍"), isDark: true, isFlipped: true, count: 3)
        let rect = CGRect(x: 1, y: 2, width: 70, height: 70)
        let record = StoryChromeAreaRecord.reaction(index: 2, key: "7.5", area: area, rect: rect, sticker: "storyChrome:layer.reaction.2.b", counter: "storyChrome:counter.2")
        guard case let .record(fields) = record else { return XCTFail("The reaction record is missing") }
        XCTAssertEqual(fields["id"], Value.string("area7.5.2"))
        XCTAssertEqual(fields["flip"], Value.double(-1))
        XCTAssertEqual(fields["rotation"], Value.double(15))
        XCTAssertEqual(fields["cover"], Value.string(StoryChromeImages.areaCoverDark))
        XCTAssertEqual(fields["stickerScale"], Value.double(0.8))
        XCTAssertEqual(fields["counter"], Value.string("storyChrome:counter.2"))
    }
}

final class StoryChromeMusicLayoutTests: XCTestCase {
    func testPillWidthSumsTheLegacyPartsAndCapsAt280() {
        let icon = CGSize(width: 14, height: 14)
        let title = CGSize(width: 60, height: 13)
        let dot = CGSize(width: 10, height: 13)
        let artist = CGSize(width: 40, height: 13)
        let layout = StoryChromeMusicLayout.make(icon: icon, title: title, dot: dot, artist: artist, hasArtist: true)
        let full: CGFloat = 144
        XCTAssertEqual(layout.width, full)
        XCTAssertEqual(layout.icon, CGPoint(x: 8, y: 5))
        XCTAssertEqual(layout.title.x, 26)
        XCTAssertEqual(layout.dot.x, 86)
        XCTAssertEqual(layout.artist.x, 96)
        let titleOnly = StoryChromeMusicLayout.make(icon: icon, title: title, dot: CGSize.zero, artist: CGSize.zero, hasArtist: false)
        let short: CGFloat = 94
        XCTAssertEqual(titleOnly.width, short)
        let wide = StoryChromeMusicLayout.make(icon: icon, title: CGSize(width: 400, height: 13), dot: CGSize.zero, artist: CGSize.zero, hasArtist: false)
        XCTAssertEqual(wide.width, 280)
    }
}

final class StoryChromeRepostLayoutTests: XCTestCase {
    func testTallPillSitsAboveTheCaptionWithTheLegacyOffsets() {
        let layout = StoryChromeRepostLayout.make(nameSize: CGSize(width: 80, height: 16), textSize: CGSize(width: 100, height: 16), tall: true, containerTop: 540, revealed: false)
        let width: CGFloat = 113
        XCTAssertEqual(layout.width, width)
        XCTAssertEqual(layout.height, 36)
        XCTAssertEqual(layout.y, 504)
        XCTAssertEqual(layout.name, CGPoint(x: 6, y: 2))
        XCTAssertEqual(layout.text, CGPoint(x: 8, y: 17))
        XCTAssertEqual(layout.radius, 5)
    }

    func testShortPillIsRoundAndRevealingLiftsItByTen() {
        let layout = StoryChromeRepostLayout.make(nameSize: CGSize(width: 80, height: 16), textSize: CGSize.zero, tall: false, containerTop: 412, revealed: true)
        let lifted: CGFloat = 382
        let width: CGFloat = 91
        XCTAssertEqual(layout.height, 20)
        XCTAssertEqual(layout.radius, 10)
        XCTAssertEqual(layout.y, lifted)
        XCTAssertEqual(layout.width, width)
    }

    func testLabelsAreLimitedToTheStoryWidthMinusTheLegacyInsets() {
        XCTAssertEqual(StoryChromeRepostLayout.labelWidth(storyWidth: 360), 325)
        XCTAssertEqual(StoryChromeRepostLayout.labelWidth(storyWidth: 10), 1)
    }
}
