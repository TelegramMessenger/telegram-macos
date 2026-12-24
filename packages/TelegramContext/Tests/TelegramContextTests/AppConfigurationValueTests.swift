import TelegramCore
import XCTest
@testable import TelegramContext

final class AppConfigurationValueTests: XCTestCase {
    func testChannelAdRestrictionUsesOnlyExactLevelsFromTheCurrentSnapshot() {
        var configuration = AppConfiguration.defaultValue
        XCTAssertEqual(configuration.channelRestrictAdsLevel, 50)
        let cases: [(JSON, Int32)] = [
            (.number(12), 12), (.number(0), 0), (.number(-1), -1), (.number(12.75), 50),
            (.number(Double(Int32.max)), Int32.max), (.number(Double(Int32.max) + 1), 50),
            (.number(.nan), 50), (.bool(true), 50), (.string("12"), 50), (.null, 50)
        ]
        for (input, expected) in cases {
            configuration.data = .dictionary([
                "channel_restrict_sponsored_level_min": input,
                "channel_emoji_status_level_min": .number(17)
            ])
            XCTAssertEqual(configuration.channelRestrictAdsLevel, expected)
        }
        configuration.data = .dictionary([:])
        XCTAssertEqual(configuration.channelRestrictAdsLevel, 50)
    }

    func testAffiliatePrefixesAreReadAsAList() {
        var configuration = AppConfiguration.defaultValue
        XCTAssertEqual(configuration.affiliateStartPrefixes, ["_tgr_"])
        configuration.data = .dictionary(["starref_start_param_prefixes": .array([.string("_a_"), .string("_b_")])])
        XCTAssertEqual(configuration.affiliateStartPrefixes, ["_a_", "_b_"])
        for value in [JSON.string("_a_"), .array([]), .array([.number(1)])] {
            configuration.data = .dictionary(["starref_start_param_prefixes": value])
            XCTAssertEqual(configuration.affiliateStartPrefixes, ["_tgr_"])
        }
    }

    func testGroupProfileIconUsesTheGroupKeyWithoutWhitespace() {
        var configuration = AppConfiguration.defaultValue
        XCTAssertEqual(configuration.groupProfileIconLevel, 7)
        configuration.data = .dictionary([
            "group_profile_bg_icon_level_min": .number(12),
            "group_profile_bg_icon_level_min ": .number(42),
            "channel_profile_bg_icon_level_min": .number(15)
        ])
        XCTAssertEqual(configuration.groupProfileIconLevel, 12)
    }

    func testChannelAutotranslationKeepsItsOwnDefault() {
        var configuration = AppConfiguration.defaultValue
        XCTAssertEqual(configuration.channelAutotranslationLevel, 3)
        configuration.data = .dictionary(["channel_emoji_status_level_min": .number(17)])
        XCTAssertEqual(configuration.channelAutotranslationLevel, 3)
        configuration.data = .dictionary(["channel_autotranslation_level_min": .string("4")])
        XCTAssertEqual(configuration.channelAutotranslationLevel, 3)
        configuration.data = .dictionary(["channel_autotranslation_level_min": .number(4)])
        XCTAssertEqual(configuration.channelAutotranslationLevel, 4)
    }

    func testInvalidBoostLevelOnlyResetsThatRequirement() {
        var configuration = AppConfiguration.defaultValue
        for invalid in [4.75, Double(Int32.max) + 1, Double(Int32.min) - 1, .nan, .infinity] {
            configuration.data = .dictionary([
                "group_profile_bg_icon_level_min": .number(11),
                "channel_autotranslation_level_min": .number(invalid)
            ])
            XCTAssertEqual(configuration.channelAutotranslationLevel, 3)
            XCTAssertEqual(configuration.groupProfileIconLevel, 11)
            configuration.data = .dictionary([
                "group_profile_bg_icon_level_min": .number(invalid),
                "channel_autotranslation_level_min": .number(11)
            ])
            XCTAssertEqual(configuration.channelAutotranslationLevel, 11)
            XCTAssertEqual(configuration.groupProfileIconLevel, 7)
        }
    }

    func testScalarReadsMatchValueTypesAndRespectDefaults() {
        var configuration = AppConfiguration.defaultValue
        let cases: [JSON?] = [nil, .null, .array([.number(5)]), .dictionary([:]), .dictionary(["key": .null]),
                              .dictionary(["key": .number(0)]), .dictionary(["key": .number(1)]),
                              .dictionary(["key": .number(-12.875)]), .dictionary(["key": .number(81.75)]),
                              .dictionary(["key": .bool(true)]), .dictionary(["key": .bool(false)]),
                              .dictionary(["key": .string("true")]), .dictionary(["key": .string("東京")]),
                              .dictionary(["key": .array([.number(0)])]), .dictionary(["key": .dictionary(["inner": .bool(true)])])]
        for data in cases {
            configuration.data = data
            let reference = data?["key"]
            let number = reference as? Double
            XCTAssertEqual(configuration.getGeneralValue("key", orElse: 331), number.map { Int32($0) } ?? 331)
            XCTAssertEqual(configuration.getGeneralValueDouble("key", orElse: 0.25), number ?? 0.25)
            XCTAssertEqual(configuration.getStringValue("key", orElse: "other"), reference as? String ?? "other")
            for fallback in [true, false] {
                XCTAssertEqual(configuration.getBoolValue("key", orElse: fallback), reference as? Bool ?? fallback)
            }
        }
    }

    func testConfigurationUpdatesWithTheSameHashAreVisible() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["rich_message_posting": .string("disabled"), "limit": .number(4_294_967_297)])
        XCTAssertFalse(configuration.isRichTextEditorEnabled)
        configuration.data = .dictionary(["rich_message_posting": .string("enabled"), "limit": .number(-42)])
        XCTAssertTrue(configuration.isRichTextEditorEnabled)
        XCTAssertEqual(configuration.getGeneralValue("limit", orElse: -1), -42)
    }

    func testIntegerFallbacksForOutOfRangeNumbers() {
        var configuration = AppConfiguration.defaultValue
        for value in [Double(Int32.max) + 1, Double(Int32.min) - 1, .infinity, -.infinity, .nan] {
            configuration.data = .dictionary(["limit": .number(value)])
            XCTAssertEqual(configuration.getGeneralValue("limit", orElse: 37), 37)
        }
    }

    func testIntegerConversionTruncatesBeforeCheckingBounds() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["max": .number(Double(Int32.max) + 0.5),
                                          "min": .number(Double(Int32.min) - 0.5)])
        XCTAssertEqual(configuration.getGeneralValue("max", orElse: 0), Int32.max)
        XCTAssertEqual(configuration.getGeneralValue("min", orElse: 0), Int32.min)
    }
}
