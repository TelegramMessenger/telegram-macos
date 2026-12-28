import XCTest
@testable import TelegramHelpers

final class EmojiReplacementsTests: XCTestCase {
    func testEveryShortcutIsAStandaloneToken() {
        XCTAssertEqual(emojiReplacements.keys.filter { $0.utf16.count < 2 || $0.contains(where: \.isWhitespace) }, [])
    }

    func testEveryFlagOfThePanelHasAShortcut() {
        let flags = EmojiOrdering.bundled.categories[EmojiCategory.flags.rawValue].filter { $0.unicodeScalars.allSatisfy { (0x1F1E6 ... 0x1F1FF).contains($0.value) } }
        XCTAssertEqual(Set(flags), Set(emojiReplacements.filter { $0.key.hasPrefix(":flag_") && $0.key.count == 9 }.values))
        XCTAssertEqual([":flag_de:", ":flag_gb:", ":flag_uk:", ":flag_zw:", ":flag_black:"].map { emojiReplacements[$0] }, ["🇩🇪", "🇬🇧", "🇬🇧", "🇿🇼", "🏴"])
        XCTAssertEqual([":clock1:", ":clock12:", ":clock130:", ":clock1230:", ":clock13:"].map { emojiReplacements[$0] }, ["🕐", "🕛", "🕜", "🕧", nil])
    }
}
