import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import ReactionsLayout

final class ReactionsLayoutTests: XCTestCase {
    private let font = LoomFont.systemFont(ofSize: 13)
    private let ink = LoomColor(red: 0, green: 0, blue: 0, alpha: 1)

    private func text(_ facts: ReactionFacts<String>, tag: String? = nil, avatars: Int = 0, mode: ReactionsMode = .full) -> ReactionText? {
        ReactionText(facts, tagTitle: tag, avatars: avatars, mode: mode, font: font, color: ink) { "\($0)" }
    }

    private func rows(_ widths: [CGFloat?], width: CGFloat) throws -> ReactionRows {
        let chips = widths.map { ReactionChip(reaction("a"), textWidth: $0, avatars: 0, mode: .full) }
        return try XCTUnwrap(ReactionDocument.rules().rows(chips, metrics: .standard, width: width))
    }

    func testMostUsedComesFirstAndMyVoteDoesNotCount() throws {
        let rules = try ReactionDocument.rules()
        XCTAssertEqual(rules.order([reaction("a"), reaction("b", 2, order: 1), reaction("c"), reaction("d", 2, order: 0), reaction("e", 5)]), [4, 3, 1, 0, 2])
        XCTAssertEqual(rules.order([reaction("a", 5), reaction("s", 2, kind: .stars), reaction("b", 8)]), [0, 1, 2])
        XCTAssertEqual(rules.order([ReactionFacts<String>]()), [])
    }

    func testABrokenPlanKeepsTheGivenOrderAndMeasuresNothing() {
        let given = [reaction("a"), reaction("b", 9)]
        let chips = given.map { ReactionChip($0, textWidth: 7, avatars: 0, mode: .full) }
        for plan: Value? in [nil, .null, [1], [1, 1], [0, 2], ["frames": [["x": 0]]]] {
            let rules = ReactionRules { _, _ in plan }
            XCTAssertEqual(rules.order(given), [0, 1])
            XCTAssertNil(rules.rows(chips, metrics: .standard, width: 100))
        }
    }

    func testDirectChatsShowWhoReactedInsteadOfTheCounter() {
        let audience = ReactionAudience<String, String>(mode: .full, isDirect: true, isChannel: false, own: "me", partner: "friend", counts: [9], recent: [("a", "other")])
        XCTAssertEqual(audience.avatars(reaction("a", 1, order: 0)), ["me"])
        XCTAssertEqual(audience.avatars(reaction("a", 2, order: 0)), ["me", "friend"])
        XCTAssertEqual(audience.avatars(reaction("a", 1)), ["friend"])
        let unknown = ReactionAudience<String, String>(mode: .full, isDirect: true, isChannel: false, own: nil, partner: nil, counts: [1], recent: [])
        XCTAssertEqual(unknown.avatars(reaction("a", 2, order: 0)), [])
    }

    func testGroupsShowAvatarsUpToThreeReactionsWhenEveryoneIsKnown() {
        func avatars(_ counts: [Int32], mode: ReactionsMode = .full, isChannel: Bool = false, _ facts: ReactionFacts<String>) -> [String] {
            ReactionAudience<String, String>(mode: mode, isDirect: false, isChannel: isChannel, own: "me", partner: "group", counts: counts,
                                             recent: [("a", "x"), ("b", "y"), ("a", "z")]).avatars(facts)
        }
        XCTAssertEqual(avatars([2, 1], reaction("a", 2)), ["x", "z"])
        XCTAssertEqual(avatars([3], reaction("a", 3)), [])
        XCTAssertEqual(avatars([2, 2], reaction("a", 2)), [])
        XCTAssertEqual(avatars([2, 1], isChannel: true, reaction("a", 2)), [])
        XCTAssertEqual(avatars([2, 1], mode: .tag, reaction("a", 2)), [])
    }

    func testOnlyKnownArtworkIsShownAndTheEmptyReactionTakesTheFirst() {
        XCTAssertEqual(reaction("b").artwork(in: ["a", "b"]) { $0 }, "b")
        XCTAssertNil(reaction("c").artwork(in: ["a", "b"]) { $0 })
        XCTAssertEqual(reaction("").artwork(in: ["a", "b"]) { $0 }, "a")
        XCTAssertNil(reaction("").artwork(in: [String]()) { $0 })
    }

    func testCountersGiveWayToAvatarsAndTagTitles() {
        XCTAssertEqual(text(reaction("a", 14))?.string, "14")
        XCTAssertNil(text(reaction("a", 2), avatars: 2))
        XCTAssertNil(text(reaction("a", 2), mode: .tag))
        XCTAssertEqual(text(reaction("a", 2), tag: "Work", mode: .tag)?.string, "Work")
        XCTAssertNil(text(reaction(""), tag: "Work"))
        XCTAssertEqual(text(reaction("a"), tag: "", mode: .tag)?.size.width, 0)
    }

    func testTitlesAreMeasuredOnOneLineInAnyScript() throws {
        let one = try XCTUnwrap(text(reaction("a", 7)))
        XCTAssertGreaterThan(one.size.width, 0)
        for title in ["עבודה חשובה", "👨‍👩‍👧‍👦", "Work 🔥"] {
            let single = ReactionText(title, font: font, color: ink), double = ReactionText(title + title, font: font, color: ink)
            XCTAssertGreaterThan(double.size.width, single.size.width, title)
            XCTAssertEqual(double.size.height, single.size.height, title)
        }
    }

    func testChipsWrapIntoRowsOfEqualCount() throws {
        let wide = try rows([40, 30, 20, 20, 20], width: 172)
        XCTAssertEqual(wide.frames.map(\.minY), [0, 0, 31, 31, 62])
        XCTAssertEqual(wide.frames.map(\.width), [81, 71, 61, 61, 61])
        XCTAssertEqual([wide.size, wide.lastLineSize], [CGSize(width: 157, height: 88), CGSize(width: 61, height: 26)])
        XCTAssertFalse(wide.oneLine)
    }

    func testOneRowAndANarrowColumn() throws {
        let single = try rows([40, nil], width: 500)
        XCTAssertTrue(single.oneLine)
        XCTAssertEqual(single.frames, [CGRect(x: 0, y: 0, width: 81, height: 26), CGRect(x: 86, y: 0, width: 26, height: 26)])
        let narrow = try rows([40, 40], width: 1)
        XCTAssertEqual(narrow.frames.map(\.origin), [.zero, CGPoint(x: 0, y: 31)])
        XCTAssertEqual(narrow.size, CGSize(width: 81, height: 57))
        let empty = try rows([], width: 100)
        XCTAssertEqual([empty.size, empty.lastLineSize, ReactionRows.unmeasured.lastLineSize], [.zero, .zero, .zero])
    }

    func testCaptionsPickTheirBody() {
        XCTAssertNil(CompactCaptionRules([], expandableQuotesOnly: false))
        XCTAssertNil(CompactCaptionRules([.plain], expandableQuotesOnly: false))
        XCTAssertNil(CompactCaptionRules([.rich], expandableQuotesOnly: true))
        let rich = CompactCaptionRules([.plain, .rich], expandableQuotesOnly: false), folded = CompactCaptionRules([.expandableQuote], expandableQuotesOnly: true)
        XCTAssertEqual([rich?.body(hasBlocks: false), rich?.body(hasBlocks: true), folded?.body(hasBlocks: true)], [.spans, .paragraph, .folded])
    }

    func testPlainTextReplacesOnlyAFailedRichCaption() throws {
        let rich = try XCTUnwrap(CompactCaptionRules([.rich], expandableQuotesOnly: false))
        let folded = try XCTUnwrap(CompactCaptionRules([.expandableQuote], expandableQuotesOnly: false))
        XCTAssertEqual(rich.layout(nil, fallbackPlain: true) { "plain" }, "plain")
        XCTAssertEqual(rich.layout("rich", fallbackPlain: true) { "plain" }, "rich")
        XCTAssertNil(rich.layout(nil, fallbackPlain: false) { "plain" })
        XCTAssertNil(folded.layout(nil, fallbackPlain: true) { "plain" })
    }

    func testTimeFollowsTheLastLineOrTheWholeQuote() {
        func width(_ endsInBlock: Bool, _ timeFollows: Bool) -> CGFloat? {
            CompactCaptionRules.lastLine(width: 30, endsInBlock: endsInBlock, blockWidth: 90, timeFollows: timeFollows)?.width
        }
        XCTAssertEqual([width(false, true), width(true, true), width(true, false)], [30, 90, nil])
        XCTAssertEqual(CompactCaptionRules.lastLine(width: 30, endsInBlock: false, blockWidth: 90, timeFollows: true)?.single, false)
    }
}
