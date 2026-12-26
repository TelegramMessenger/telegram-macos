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

    private func limits(_ served: [String: JSON]? = nil) -> PremiumLimitConfig {
        var configuration = AppConfiguration.defaultValue
        configuration.data = served.map(JSON.dictionary)
        return PremiumLimitConfig(appConfiguration: configuration)
    }

    func testEveryLimitFollowsTheServerForItsOwnTier() {
        let megabyte = 1024 * 1024
        let rows: [(PremiumLimit, String, Int, Int)] = [
            (.channels, "channels_limit", 500, 1000), (.publicLinks, "channels_public_limit", 10, 20),
            (.savedGifs, "saved_gifs_limit", 200, 400), (.favoriteStickers, "stickers_faved_limit", 5, 10),
            (.folders, "dialog_filters_limit", 10, 30), (.folderChats, "dialog_filters_chats_limit", 100, 200),
            (.folderLinks, "chatlist_invites_limit", 3, 100), (.sharedFolders, "chatlists_joined_limit", 2, 20),
            (.pinnedChats, "dialogs_pinned_limit", 5, 10), (.archivedPinnedChats, "dialogs_folder_pinned_limit", 100, 200),
            (.captionLength, "caption_length_limit", 1024, 2048), (.messageLength, "message_length_limit", 4096, 4096),
            (.aboutLength, "about_length_limit", 70, 140), (.uploadBytes, "upload_max_fileparts", 2000 * megabyte, 4000 * megabyte),
        ]
        XCTAssertEqual(Set(rows.map(\.0)), Set(PremiumLimit.allCases))
        for (limit, key, free, premium) in rows {
            func number(_ served: Int) -> Int { limit == .uploadBytes ? served / 2 * megabyte : served }
            for config in [limits(), limits([:]), limits([key: .number(9000)]), limits([key + "_default": .string("9000"), key + "_premium": .null])] {
                XCTAssertEqual(config.value(limit, premium: false), free, key)
                XCTAssertEqual(config.value(limit, premium: true), premium, key)
            }
            let onlyFree = limits([key + "_default": .number(9000)]), onlyPremium = limits([key + "_premium": .number(9002)])
            XCTAssertEqual(onlyFree.value(limit, premium: false), number(9000), key)
            XCTAssertEqual(onlyFree.value(limit, premium: true), premium, key)
            XCTAssertEqual(onlyPremium.value(limit, premium: false), free, key)
            XCTAssertEqual(onlyPremium.value(limit, premium: true), number(9002), key)
        }
    }

    func testUnreadableNumbersKeepTheBuiltInLimit() {
        let config = limits([
            "channels_limit_default": .number(600.75), "channels_limit_premium": .number(Double(Int.max)),
            "about_length_limit_premium": .number(.nan), "caption_length_limit_default": .number(.infinity),
            "message_length_limit_default": .number(100), "upload_max_fileparts_default": .number(4001.5), "premium_gift_attach_menu_icon": .bool(true),
        ])
        XCTAssertEqual(config.value(.channels, premium: false), 600)
        XCTAssertEqual(config.value(.channels, premium: true), 1000)
        XCTAssertEqual(config.value(.aboutLength, premium: true), 140)
        XCTAssertEqual(config.value(.captionLength, premium: false), 1024)
        XCTAssertEqual(config.value(.messageLength, premium: false), 4096)
        XCTAssertEqual(config.value(.uploadBytes, premium: false), 2000 * 1024 * 1024)
        XCTAssertTrue(config.show_premium_gift_in_attach_menu && !limits().show_premium_gift_in_attach_menu)
    }

    func testUploadSizeOverflowUsesTheBuiltInSizeOfTheTier() {
        let config = limits(["upload_max_fileparts_default": .number(1.0e15), "upload_max_fileparts_premium": .number(-1.0e15)])
        XCTAssertEqual(config.value(.uploadBytes, premium: false), 2000 * 1024 * 1024)
        XCTAssertEqual(config.value(.uploadBytes, premium: true), 4000 * 1024 * 1024)
    }

    func testMoreIsOfferedOnlyAtTheFreeLimitWherePremiumCanBeBought() {
        let open = limits(["premium_purchase_blocked": .bool(false), "saved_gifs_limit_default": .number(30)])
        for (limit, count, premium, offered) in [
            (.savedGifs, 29, false, false), (.savedGifs, 30, false, true), (.savedGifs, 31, false, true), (.savedGifs, 400, true, false),
            (.favoriteStickers, 4, false, false), (.favoriteStickers, 5, false, true), (.favoriteStickers, 10, true, false),
        ] as [(PremiumLimit, Int, Bool, Bool)] {
            XCTAssertEqual(open.offersMore(limit, count: count, isPremium: premium), offered, "\(limit) \(count)")
            XCTAssertFalse(limits().offersMore(limit, count: count, isPremium: premium), "\(limit) \(count)")
        }
    }
}
