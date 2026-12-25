import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class ChatActivityRulesTests: XCTestCase {
    private let anna = PickerPeers.user(1, "Anna", last: "B"), boris = PickerPeers.user(2, "Boris"), clara = PickerPeers.user(3, "Clara")
    private let group = PickerPeers.id(7, Namespaces.Peer.CloudGroup)

    private func summary(_ activities: [(Peer, PeerInputActivity)], in peerId: PeerId? = nil, compact: Bool = false) -> ChatActivitySummary? {
        ChatActivitySummary(activities, in: peerId ?? group, includesCompactTitle: compact,
                            title: { [($0 as? TelegramUser)?.firstName, ($0 as? TelegramUser)?.lastName].compactMap { $0 }.joined(separator: " ") },
                            compactTitle: { ($0 as? TelegramUser)?.firstName ?? "" })
    }

    func testOnePersonIsNamedOnlyInGroups() {
        XCTAssertNil(summary([]))
        XCTAssertEqual(summary([(anna, .recordingVoice)])?.text, .one(.recordingVoice, name: "Anna"))
        XCTAssertEqual(summary([(anna, .recordingVoice)], in: anna.id)?.text, .one(.recordingVoice, name: nil))
        XCTAssertEqual(summary([(anna, .typingText)], in: PickerPeers.id(1, Namespaces.Peer.SecretChat))?.text, .one(.typing, name: nil))
        XCTAssertEqual(summary([(anna, .seeingEmojiInteraction(emoticon: "🎉"))])?.fallback, .seeingEmojiInteraction("🎉"))
        XCTAssertEqual(summary([(anna, .uploadingInstantVideo(progress: 1))])?.fallback, .typing)
    }

    func testTwoPeopleAreNamedUnlessTheyDoTheSame() {
        XCTAssertEqual(summary([(anna, .typingText), (boris, .typingText)])?.text, .names("Anna, Boris"))
        XCTAssertEqual(summary([(anna, .playingGame), (boris, .recordingVoice)])?.text, .names("Anna, Boris"))
        XCTAssertEqual(summary([(anna, .playingGame), (boris, .playingGame)])?.text, .several(.playingGame, first: "Anna B", others: 1))
        XCTAssertEqual(summary([(anna, .uploadingFile(progress: 1)), (boris, .uploadingFile(progress: 2))])?.text, .names("Anna, Boris"))
        XCTAssertEqual(summary([(anna, .seeingEmojiInteraction(emoticon: "🎉")), (boris, .seeingEmojiInteraction(emoticon: "🎉"))])?.text, .several(.typing, first: "Anna B", others: 1))
    }

    func testMorePeopleAreCountedAndTheShortNameIsOfferedWhenItDiffers() {
        let mixed = summary([(anna, .recordingVoice), (boris, .typingText), (clara, .playingGame)], compact: true)
        XCTAssertEqual(mixed?.text, .several(.typing, first: "Anna B", others: 2))
        XCTAssertEqual(mixed?.compactTitle, .several(.typing, first: "Anna", others: 2))
        XCTAssertEqual(mixed?.fallback, .typing)
        XCTAssertNil(summary([(boris, .choosingSticker), (anna, .choosingSticker)], compact: true)?.compactTitle)
        XCTAssertNil(summary([(anna, .choosingSticker), (boris, .choosingSticker)])?.compactTitle)
    }
}
