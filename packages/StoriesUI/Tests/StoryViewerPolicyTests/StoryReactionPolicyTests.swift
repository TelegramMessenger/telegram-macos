import XCTest
@testable import StoryViewerPolicy

final class StoryReactionPolicyTests: XCTestCase {
    private struct File: Equatable {
        let text: String?
        let premium: Bool
    }
    private typealias Pick = StoryReactionPick<File>
    private enum Outcome: Equatable {
        case like, plain(String), animated(String, Int64, File), premium, ignore
    }

    private func observe<T>(_ decision: StoryReactionDecision<T>, _ admitted: (T) -> Outcome) -> Outcome {
        switch decision {
        case let .apply(value): return admitted(value)
        case .offerPremium: return .premium
        case .ignore: return .ignore
        }
    }

    private func like(_ pick: Pick, _ subscriber: Bool) -> Outcome {
        observe(pick.like(subscribed: subscriber, premiumEmoji: \.premium)) { _ in .like }
    }

    private func reply(_ pick: Pick, _ subscriber: Bool) -> Outcome {
        observe(pick.reply(subscribed: subscriber, premiumEmoji: \.premium, text: \.text)) { value in
            value.custom.map { .animated(value.text, $0.id, $0.file) } ?? .plain(value.text)
        }
    }

    func testBuiltinsAndStars() {
        let emoji = "👩🏽‍🚀"
        for subscriber in [false, true] {
            XCTAssertEqual(like(.builtin(emoji), subscriber), .like)
            XCTAssertEqual(reply(.builtin(emoji), subscriber), .plain(emoji))
            XCTAssertEqual(like(.stars, subscriber), .ignore)
            XCTAssertEqual(reply(.stars, subscriber), .ignore)
        }
    }

    func testCustomLikeAndReplyDifferentiateMissingFileAndMissingOrEmptyText() {
        for subscriber in [false, true] {
            XCTAssertEqual(like(.custom(42, nil), subscriber), .like)
            XCTAssertEqual(reply(.custom(42, nil), subscriber), .ignore)
            for premium in [false, true] {
                for text: String? in [nil, "", "🧑🏽‍🚀"] {
                    let file = File(text: text, premium: premium)
                    let pick = Pick.custom(42, file)
                    let gated = premium && !subscriber
                    XCTAssertEqual(like(pick, subscriber), gated ? .premium : .like)
                    let expected: Outcome = text.map { gated ? .premium : .animated($0, 42, file) } ?? .ignore
                    XCTAssertEqual(reply(pick, subscriber), expected)
                }
            }
        }
    }

    func testReplyReadsTextBeforePremiumAndOnlyWhenNeeded() {
        var reads: [String] = []
        func subscribed() -> Bool { reads.append("account"); return false }
        let premium: (File) -> Bool = { reads.append("file premium"); return $0.premium }
        let text: (File) -> String? = { reads.append("text"); return $0.text }
        let missingText = Pick.custom(42, File(text: nil, premium: true))
        _ = missingText.reply(subscribed: subscribed(), premiumEmoji: premium, text: text)
        XCTAssertEqual(reads, ["text"])
        reads = []
        _ = Pick.custom(42, File(text: "", premium: true)).reply(subscribed: subscribed(), premiumEmoji: premium, text: text)
        XCTAssertEqual(reads, ["text", "file premium", "account"])
        reads = []
        _ = Pick.builtin("x").reply(subscribed: subscribed(), premiumEmoji: premium, text: text)
        _ = Pick.stars.like(subscribed: subscribed(), premiumEmoji: premium)
        _ = Pick.custom(42, nil).like(subscribed: subscribed(), premiumEmoji: premium)
        XCTAssertTrue(reads.isEmpty)
    }

    func testPickerReplacesAnotherLikeButQuickHeartClearsIt() {
        for quickHeart in [false, true] {
            XCTAssertEqual(storyLikeSelection(current: nil, picked: "❤️", resetIfNeeded: quickHeart), "❤️")
            XCTAssertNil(storyLikeSelection(current: "❤️", picked: "❤️", resetIfNeeded: quickHeart))
            XCTAssertEqual(storyLikeSelection(current: "☀️", picked: "❤️", resetIfNeeded: quickHeart), quickHeart ? nil : "❤️")
        }
    }
}
