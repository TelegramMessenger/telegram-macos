@testable import ClientApp
import TelegramCore
import XCTest
import TelegramEngineBackend

final class ClientReactionsTests: XCTestCase {
    private let like = MessageReaction.Reaction.builtin("👍"), fire = MessageReaction.Reaction.builtin("🔥"), custom = MessageReaction.Reaction.custom(42)

    func testNamesSurviveTheDocument() {
        for reaction in [like, custom, .stars] { XCTAssertEqual(ReactionRules.reaction(ReactionRules.id(reaction)), reaction) }
        XCTAssertNil(ReactionRules.reaction(""))
        XCTAssertNil(ReactionRules.reaction("custom:duck"))
    }

    func testOrderIgnoresTheOwnVote() {
        let shown = [MessageReaction(value: like, count: 2, chosenOrder: nil), MessageReaction(value: fire, count: 3, chosenOrder: 0), MessageReaction(value: custom, count: 5, chosenOrder: nil), MessageReaction(value: .stars, count: 1, chosenOrder: nil)]
        XCTAssertEqual(ReactionRules.ordered(shown).map(\.value), [.stars, custom, like, fire])
    }

    func testTogglingRespectsTheLimit() {
        let chosen = [MessageReaction(value: like, count: 1, chosenOrder: 0)]
        XCTAssertEqual(ReactionRules.toggled(like, in: chosen, limit: 1), [])
        XCTAssertEqual(ReactionRules.toggled(fire, in: chosen, limit: 1), [fire])
        XCTAssertEqual(ReactionRules.toggled(fire, in: chosen, limit: 3), [like, fire])
    }

    func testOffersFollowTheChat() {
        func offered(_ allowed: PeerAllowedReactions, most: Int32? = nil, present: [MessageReaction] = []) -> [MessageReaction.Reaction] {
            ReactionRules.offered(nil, settings: PeerReactionSettings(allowedReactions: allowed, maxReactionCount: most, starsAllowed: nil), present: present, isPremium: false)
        }
        XCTAssertEqual(offered(.empty), [])
        XCTAssertEqual(offered(.limited([fire, custom])), [fire, custom])
        XCTAssertEqual(offered(.all).count, ReactionRules.usual.count)
        XCTAssertEqual(offered(.all, most: 1, present: [MessageReaction(value: fire, count: 1, chosenOrder: nil)]), [fire])
    }
}
