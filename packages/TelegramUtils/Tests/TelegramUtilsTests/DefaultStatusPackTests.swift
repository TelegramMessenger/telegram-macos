import XCTest
import TelegramCore
import TelegramUtils

final class DefaultStatusPackTests: XCTestCase {
    func testBuiltInStatusReferencesIgnoreAccessHash() {
        for id: Int64 in [773947703670341676, 2964141614563343] {
            for hash: Int64 in [.min, -1, 0, 1, .max] {
                XCTAssertTrue(isDefaultStatusesPackId(.id(id: id, accessHash: hash)), "id=\(id), hash=\(hash)")
            }
        }
        XCTAssertTrue(isDefaultStatusesPackId(.iconStatusEmoji))
    }

    func testOtherReferencesAreNotDefaultStatusPacks() {
        let references: [StickerPackReference?] = [
            nil, .name(""), .name("773947703670341676"), .animatedEmoji,
            .dice("🎲"), .animatedEmojiAnimations, .premiumGifts,
            .emojiGenericAnimations, .iconTopicEmoji, .iconChannelStatusEmoji, .tonGifts,
        ] + [Int64.min, -1, 0, 1, 773947703670341675, 773947703670341677,
             2964141614563342, 2964141614563344, Int64.max].map { .id(id: $0, accessHash: 773947703670341676) }
        for reference in references { XCTAssertFalse(isDefaultStatusesPackId(reference), String(describing: reference)) }
    }
}
