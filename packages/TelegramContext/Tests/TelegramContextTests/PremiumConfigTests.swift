import TelegramCore
import XCTest
@testable import TelegramContext

final class PremiumConfigTests: XCTestCase {
    func testPurchaseFlagFollowsEachSnapshotAndDefaultsToBlocked() {
        var snapshot = AppConfiguration.defaultValue
        let key = "premium_purchase_blocked"
        let inputs: [(JSON?, Bool)] = [
            (nil, true), (.dictionary([:]), true), (.dictionary([key: .bool(false)]), false),
            (.dictionary([key: .bool(true)]), true), (.dictionary([key: .string("false")]), true),
            (.dictionary([key: .number(0)]), true), (.dictionary([key: .null]), true),
            (.dictionary([key: .array([.bool(false)])]), true), (.array([]), true),
            (.dictionary([key: .bool(false), "channels_limit_default": .number(800)]), false)
        ]
        for (data, blocked) in inputs {
            snapshot.data = data
            XCTAssertEqual(PremiumLimitConfig.isPurchaseBlocked(in: snapshot), blocked)
            XCTAssertEqual(PremiumLimitConfig(appConfiguration: snapshot).premium_purchase_blocked, blocked)
        }
    }

    func testSnapshotConvertsPartsAndKeepsDefaultsForMissingKeys() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary([
            "channels_limit_default": .number(600.75),
            "channels_limit_premium": .string("other"),
            "dialog_filters_chats_limit_default": .number(49),
            "dialog_filters_chats_limit_premium": .number(120),
            "upload_max_fileparts_default": .number(4001.5),
            "upload_max_fileparts_premium": .number(5),
            "premium_gift_attach_menu_icon": .bool(true)
        ])
        let limits = PremiumLimitConfig(appConfiguration: configuration)
        XCTAssertEqual(limits.channels_limit_default, 600)
        XCTAssertEqual(limits.channels_limit_premium, 1000)
        XCTAssertEqual(limits.dialog_filters_chats_limit_default, 49)
        XCTAssertEqual(limits.dialog_filters_chats_limit_premium, 120)
        XCTAssertEqual(limits.dialog_filters_pinned_limit_default, 49)
        XCTAssertEqual(limits.dialog_filters_pinned_limit_premium, 120)
        XCTAssertEqual(limits.upload_max_fileparts_default, 2000 * 1024 * 1024)
        XCTAssertEqual(limits.upload_max_fileparts_premium, 2 * 1024 * 1024)
        XCTAssertTrue(limits.show_premium_gift_in_attach_menu)
        XCTAssertTrue(limits.premium_purchase_blocked)
    }

    func testUnrepresentableLimitFallsBackWithoutDiscardingOtherFields() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary([
            "channels_limit_default": .number(Double(Int.max)),
            "about_length_limit_premium": .number(.nan),
            "caption_length_limit_default": .number(.infinity),
            "community_invites_limit_default": .number(20)
        ])
        let limits = PremiumLimitConfig(appConfiguration: configuration)
        XCTAssertEqual(limits.channels_limit_default, 500)
        XCTAssertEqual(limits.about_length_limit_premium, 140)
        XCTAssertEqual(limits.caption_length_limit_default, 1024)
        XCTAssertEqual(limits.community_invites_limit_default, 20)
    }

    func testUploadByteLimitOverflowUsesTheMatchingTierDefault() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary([
            "upload_max_fileparts_default": .number(1.0e15),
            "upload_max_fileparts_premium": .number(-1.0e15)
        ])
        let limits = PremiumLimitConfig(appConfiguration: configuration)
        XCTAssertEqual(limits.upload_max_fileparts_default, 2000 * 1024 * 1024)
        XCTAssertEqual(limits.upload_max_fileparts_premium, 4000 * 1024 * 1024)
    }
}
