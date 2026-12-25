import InAppSettings
import XCTest

final class PremiumValueTests: XCTestCase {
    func testBusinessPerkDisplayClassification() {
        let business: [PremiumValue] = [
            .business_location, .business_hours, .quick_replies, .greeting_message,
            .away_message, .business_bots, .business_intro, .business_links,
        ]
        let regular: [PremiumValue] = [
            .double_limits, .more_upload, .faster_download, .voice_to_text,
            .no_ads, .infinite_reactions, .emoji_status, .premium_stickers,
            .animated_emoji, .advanced_chat_management, .profile_badge,
            .animated_userpics, .translations, .stories, .wallpapers,
            .peer_colors, .saved_tags, .last_seen, .message_privacy, .pm_noforwards,
            .todo, .ai_compose, .rich_formatting, .business, .folder_tags,
        ]
        for perk in business {
            XCTAssertTrue(perk.isBusiness, perk.rawValue)
        }
        for perk in regular {
            XCTAssertFalse(perk.isBusiness, perk.rawValue)
        }
        XCTAssertEqual(business.count + regular.count, 33)
        XCTAssertEqual(Set((business + regular).map { $0.rawValue }).count, 33)
    }
}
