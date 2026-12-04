import XCTest
import Postbox
import TelegramCore
@testable import StoriesUI

final class StoryStreamMessagesPlanTests: XCTestCase {
    private func peer(_ id: Int64, _ name: String = "User") -> EnginePeer {
        EnginePeer(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func message(_ stableId: Int, author: EnginePeer?, stars: Int64? = nil, date: Int32 = 1000, lifetime: Int32 = 60, text: String = "hi") -> GroupCallMessagesContext.Message {
        GroupCallMessagesContext.Message(id: .init(space: .remote, id: Int64(stableId)), stableId: stableId, isIncoming: true, author: author, isFromAdmin: false, text: text, entities: [], date: date, lifetime: lifetime, paidStars: stars)
    }

    func testPinnedKeepsOnlyUnexpiredPaidMessagesDeduplicatedByAuthorAndSortedByStars() {
        let alice = peer(1)
        let bob = peer(2)
        let pinned = [
            message(1, author: alice, stars: 50),
            message(2, author: alice, stars: 200),
            message(3, author: bob, stars: 100),
            message(4, author: bob, stars: nil),
            message(5, author: peer(3), stars: 500, date: 900, lifetime: 100),
            message(6, author: peer(4), stars: 100, date: 1000, lifetime: 60),
        ]
        let plan = StoryStreamPlan.make(messages: [], pinned: pinned, now: 1000, minimumPrice: nil, topStarPeers: [])
        XCTAssertEqual(plan.fixed.map(\.stableId), [2, 3, 6])
        XCTAssertTrue(plan.hasSpacer)
        XCTAssertEqual(plan.entryCount, 1)
    }

    func testSameStarsKeepsFirstMessageAndOrderStaysStable() {
        let alice = peer(1)
        let pinned = [
            message(1, author: alice, stars: 100),
            message(2, author: alice, stars: 100),
            message(3, author: peer(2), stars: 100),
        ]
        let plan = StoryStreamPlan.make(messages: [], pinned: pinned, now: 0, minimumPrice: nil, topStarPeers: [])
        XCTAssertEqual(plan.fixed.map(\.stableId), [1, 3])
    }

    func testMinimumPriceFiltersRowsAndPositionsComeFromTopStars() {
        let alice = peer(1)
        let bob = peer(2)
        let messages = [
            message(1, author: alice, stars: nil),
            message(2, author: bob, stars: 10),
            message(3, author: alice, stars: 30),
        ]
        let plan = StoryStreamPlan.make(messages: messages, pinned: [], now: 0, minimumPrice: 10, topStarPeers: [bob.id, alice.id])
        XCTAssertEqual(plan.rows.map(\.message.stableId), [2, 3])
        XCTAssertEqual(plan.rows.map(\.position), [1, 2])
        XCTAssertFalse(plan.hasSpacer)
    }

    func testSpacerOnlyAppearsWithFixedRows() {
        let plan = StoryStreamPlan.make(messages: [message(1, author: peer(1))], pinned: [message(2, author: peer(2), stars: 5)], now: 0, minimumPrice: nil, topStarPeers: [])
        XCTAssertTrue(plan.hasSpacer)
        XCTAssertEqual(plan.entryCount, 2)
        XCTAssertEqual(StoryStreamPlan.spacerHeight, 40)
        XCTAssertEqual(StoryStreamPlan.spacerId, "ssm.-1")
    }

    func testRowIdsKeepBetaStableIds() {
        let paid = message(7, author: peer(1), stars: 5)
        XCTAssertEqual(StoryStreamPlan.rowId(paid), "ssm.7")
        XCTAssertEqual(StoryStreamPlan.fixedId(paid), "ssf.7")
    }

    func testInitialInsertDelaysStaggerFromTopWithBottomRowFirst() {
        let withoutSpacer = StoryStreamPlan.initialInsertDelays(messageCount: 3, hasSpacer: false)
        XCTAssertEqual(withoutSpacer.count, 3)
        XCTAssertEqual(withoutSpacer[0], 0.10, accuracy: 1e-9)
        XCTAssertEqual(withoutSpacer[1], 0.05, accuracy: 1e-9)
        XCTAssertEqual(withoutSpacer[2], 0, accuracy: 1e-9)
        let withSpacer = StoryStreamPlan.initialInsertDelays(messageCount: 3, hasSpacer: true)
        XCTAssertEqual(withSpacer[0], 0.15, accuracy: 1e-9)
        XCTAssertEqual(withSpacer[2], 0.05, accuracy: 1e-9)
    }

    func testReactionsCoverNewPaidMessagesAndStarIncreases() {
        let alice = peer(1)
        let before = [
            message(1, author: alice, stars: 10),
            message(2, author: alice, stars: 20),
            message(3, author: alice, stars: nil),
        ]
        let after = [
            message(1, author: alice, stars: 10),
            message(2, author: alice, stars: 50),
            message(3, author: alice, stars: nil),
            message(4, author: alice, stars: 7),
            message(5, author: alice, stars: nil),
        ]
        let rows = after.map { StoryStreamPlan.Row(message: $0, position: nil) }
        let reactions = StoryStreamPlan.reactions(previous: before, current: rows)
        XCTAssertEqual(reactions.map(\.stableId), [4, 2])
        XCTAssertEqual(reactions.map(\.paidStars), [7, 30])
    }

    func testReactionsIgnoreDecreasesAndUnchangedMessages() {
        let alice = peer(1)
        let before = [message(1, author: alice, stars: 40)]
        let after = [message(1, author: alice, stars: 30)]
        let rows = after.map { StoryStreamPlan.Row(message: $0, position: nil) }
        XCTAssertTrue(StoryStreamPlan.reactions(previous: before, current: rows).isEmpty)
    }

    func testOwnInsertedMessageRequestsScrollToBottom() {
        let me = peer(1)
        let other = peer(2)
        let before = [message(1, author: me)]
        let sameAgain = [StoryStreamPlan.Row(message: message(1, author: me), position: nil), StoryStreamPlan.Row(message: message(2, author: other), position: nil)]
        XCTAssertFalse(StoryStreamPlan.insertsOwnMessage(previous: before, current: sameAgain, authorId: me.id))
        let mine = sameAgain + [StoryStreamPlan.Row(message: message(3, author: me), position: nil)]
        XCTAssertTrue(StoryStreamPlan.insertsOwnMessage(previous: before, current: mine, authorId: me.id))
    }

    func testRowReuseIgnoresIndexShiftsAndTracksMessageAndPosition() {
        let alice = peer(1)
        let first = StoryStreamPlan.Row(message: message(1, author: alice), position: 1)
        let same = StoryStreamPlan.Row(message: message(1, author: alice), position: 1)
        let moved = StoryStreamPlan.Row(message: message(1, author: alice), position: 2)
        let edited = StoryStreamPlan.Row(message: message(1, author: alice, text: "edited"), position: 1)
        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, moved)
        XCTAssertNotEqual(first, edited)
    }
}

final class StoryStreamBubbleMetricsTests: XCTestCase {
    private func input(body: CGSize = CGSize(width: 80, height: 16), lines: Int = 1, name: CGSize = CGSize(width: 40, height: 16), admin: Bool = false) -> StoryStreamBubbleMetrics.Input {
        .init(body: body, bodyLineCount: lines, name: name, isAdmin: admin, live: nil, adminText: nil, amount: nil, badge: nil, position: nil)
    }

    func testSingleLineRowIsAtLeast32PointsAndCentresTheBody() {
        let metrics = StoryStreamBubbleMetrics(input())
        XCTAssertEqual(metrics.rowHeight, 32)
        XCTAssertEqual(metrics.bubble.height, 26)
        let expectedWidth: CGFloat = 120
        XCTAssertEqual(metrics.bubble.width, expectedWidth)
        XCTAssertEqual(metrics.body, CGPoint(x: 32, y: 5))
        XCTAssertEqual(metrics.name, CGPoint(x: 32, y: 5))
        XCTAssertEqual(metrics.avatar, CGPoint(x: 2, y: 2))
    }

    func testTallBodyGrowsTheRowAndMovesTheAvatarWithTheText() {
        let metrics = StoryStreamBubbleMetrics(input(body: CGSize(width: 150, height: 48), lines: 3))
        XCTAssertEqual(metrics.rowHeight, 58)
        XCTAssertEqual(metrics.bubble.height, 52)
        XCTAssertEqual(metrics.body.y, 2)
        XCTAssertEqual(metrics.avatar.y, 2)
    }

    func testAdminRowStacksNameAboveBodyWithBadges() {
        var value = input(admin: true)
        value.live = CGSize(width: 20, height: 12)
        value.adminText = CGSize(width: 30, height: 12)
        let metrics = StoryStreamBubbleMetrics(value)
        XCTAssertEqual(metrics.rowHeight, 32 + 16)
        XCTAssertEqual(metrics.name, CGPoint(x: 32, y: 4))
        XCTAssertEqual(metrics.body, CGPoint(x: 32, y: 24))
        XCTAssertEqual(metrics.live, CGPoint(x: 74, y: 6))
        let expectedWidth: CGFloat = 140
        XCTAssertEqual(metrics.bubble.width, expectedWidth)
        XCTAssertEqual(metrics.adminText?.y, 6)
        XCTAssertEqual(metrics.adminText?.x, 104)
    }

    func testPaidChipsWidenTheBubbleAndAnchorToItsCorners() {
        var value = input()
        value.amount = CGSize(width: 36, height: 20)
        value.badge = CGSize(width: 28, height: 12)
        let metrics = StoryStreamBubbleMetrics(value)
        let expectedWidth: CGFloat = 186
        XCTAssertEqual(metrics.bubble.width, expectedWidth)
        XCTAssertEqual(metrics.amount, CGPoint(x: 76, y: 3))
        XCTAssertEqual(metrics.badge, CGPoint(x: 150, y: 11))
    }

    func testCrownSitsAboveTheNamePrefixAndDependsOnLineCount() {
        var one = input()
        one.position = CGSize(width: 14, height: 14)
        XCTAssertEqual(StoryStreamBubbleMetrics(one).position, CGPoint(x: 29, y: 4))
        var many = input(lines: 2)
        many.position = CGSize(width: 14, height: 14)
        XCTAssertEqual(StoryStreamBubbleMetrics(many).position, CGPoint(x: 29, y: 1))
    }

    func testFixedRowMetricsMatchTheLegacyPill() {
        let metrics = StoryStreamFixedMetrics(name: CGSize(width: 50, height: 16))
        XCTAssertEqual(metrics.rowWidth, 106)
        XCTAssertEqual(metrics.containerWidth, 92)
        XCTAssertEqual(metrics.avatar, CGPoint(x: 2, y: 4))
        XCTAssertEqual(metrics.name, CGPoint(x: 32, y: 7))
    }

    func testFixedProgressDrainsFromTheRemainingLifetime() {
        let half = StoryStreamFixedMetrics.progress(date: 100, lifetime: 60, now: 130)
        XCTAssertEqual(half.value, 0.5, accuracy: 1e-9)
        XCTAssertEqual(half.remaining, 30)
        let full = StoryStreamFixedMetrics.progress(date: 100, lifetime: 60, now: 90)
        XCTAssertEqual(full.value, 1)
        let over = StoryStreamFixedMetrics.progress(date: 100, lifetime: 60, now: 200)
        XCTAssertEqual(over.value, 0)
        XCTAssertEqual(over.remaining, 0)
    }
}

final class StoryStreamReactionFlightTests: XCTestCase {
    func testFlightStartsBelowTheColumnAndRisesItsFullHeightWithBetaKeyTimes() {
        var generator = SystemRandomNumberGenerator()
        let flight = StoryStreamReactionFlight(chip: CGSize(width: 40, height: 16), height: 300, using: &generator)
        XCTAssertEqual(flight.originY, 300)
        XCTAssertGreaterThanOrEqual(flight.originX + 20, StoryStreamReactionFlight.margin)
        XCTAssertLessThanOrEqual(flight.originX + 20, StoryStreamReactionFlight.columnWidth - StoryStreamReactionFlight.margin)
        XCTAssertTrue((5.0 ... 8.0).contains(flight.duration))
        XCTAssertEqual(flight.times.first, 0)
        XCTAssertEqual(flight.times.last, 1)
        XCTAssertEqual(flight.times, flight.times.sorted())
        XCTAssertLessThanOrEqual(flight.times.count, 128)
        XCTAssertEqual(flight.dx.count, flight.times.count)
        XCTAssertEqual(flight.dy.count, flight.times.count)
        XCTAssertEqual(flight.opacity.count, flight.times.count)
        XCTAssertEqual(flight.scale.count, flight.times.count)
        XCTAssertEqual(flight.dy.first, 0)
        XCTAssertEqual(flight.dy.last ?? 0, -300, accuracy: 1e-9)
        XCTAssertEqual(flight.dx.first, 0)
    }

    func testOpacityAndScaleFollowTheBetaKeyframes() {
        var generator = SystemRandomNumberGenerator()
        let flight = StoryStreamReactionFlight(chip: CGSize(width: 40, height: 16), height: 200, using: &generator)
        func value(_ values: [Double], at time: Double) -> Double? {
            flight.times.firstIndex(of: time).map { values[$0] }
        }
        XCTAssertEqual(value(flight.opacity, at: 0), 0.5)
        XCTAssertEqual(value(flight.opacity, at: 0.15), 1)
        XCTAssertEqual(value(flight.opacity, at: 0.7), 0.8)
        XCTAssertEqual(value(flight.opacity, at: 1), 0)
        XCTAssertEqual(value(flight.scale, at: 0), 0.9)
        XCTAssertEqual(value(flight.scale, at: 0.25), 1.05)
        XCTAssertEqual(value(flight.scale, at: 1), 1)
    }

    func testHorizontalDriftNeverLeavesTheMarginsOfTheColumn() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 50 {
            let chip = CGSize(width: 40, height: 16)
            let flight = StoryStreamReactionFlight(chip: chip, height: 240, using: &generator)
            let startX = Double(flight.originX + chip.width / 2)
            for offset in flight.dx {
                let x = startX + offset
                XCTAssertGreaterThanOrEqual(x, Double(StoryStreamReactionFlight.margin) - 1e-6)
                XCTAssertLessThanOrEqual(x, Double(StoryStreamReactionFlight.columnWidth - StoryStreamReactionFlight.margin) + 1e-6)
            }
        }
    }
}

final class StoryStreamInsertLedgerTests: XCTestCase {
    func testFirstSightingFixesTheTimelineForEveryLaterPush() {
        var ledger = StoryStreamInsertLedger()
        let first = ledger.entry(for: "ssm.1", animated: true, delay: 0.15, now: 100)
        let later = ledger.entry(for: "ssm.1", animated: false, delay: 0, now: 105)
        XCTAssertEqual(first, StoryStreamInsertLedger.Entry(animates: true, delay: 0.15, began: 100))
        XCTAssertEqual(later, first)
    }

    func testRowsFirstSeenInAnUnanimatedUpdateNeverScaleIn() {
        var ledger = StoryStreamInsertLedger()
        let entry = ledger.entry(for: "ssm.2", animated: false, delay: 0.3, now: 50)
        XCTAssertFalse(entry.animates)
        XCTAssertEqual(entry.delay, 0)
    }

    func testRetainDropsGoneIdsSoAReturningIdIsInsertedAgain() {
        var ledger = StoryStreamInsertLedger()
        _ = ledger.entry(for: "ssm.1", animated: true, delay: 0, now: 1)
        _ = ledger.entry(for: "ssm.2", animated: true, delay: 0, now: 1)
        ledger.retain(["ssm.2"])
        XCTAssertEqual(ledger.entry(for: "ssm.1", animated: true, delay: 0, now: 9).began, 9)
        XCTAssertEqual(ledger.entry(for: "ssm.2", animated: true, delay: 0, now: 9).began, 1)
    }
}
