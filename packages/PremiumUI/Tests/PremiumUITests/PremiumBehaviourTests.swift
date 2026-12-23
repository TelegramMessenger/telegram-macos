import XCTest
import AppAnalytics
import FeatureNavigation
import InAppSettings
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
@testable import PremiumUI

final class PremiumBehaviourTests: XCTestCase {
    private static let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private static let sampleGift: StarGift.Gift = {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
        return StarGift.Gift(id: 1, title: "Gift", file: file, price: 100, convertStars: 50, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
    }()

    func testLogEventsSourceValues() {
        let p = Self.peerId
        let cases: [(PremiumLogEventsSource, String)] = [
            (.deeplink(nil), "deeplink"), (.deeplink("abc"), "deeplink_abc"),
            (.settings, "settings"), (.double_limits(.channels), "double_limits__channels"),
            (.more_upload, "more_upload"), (.infinite_reactions, "infinite_reactions"),
            (.premium_stickers, "premium_stickers"), (.premium_emoji, "premium_emoji"),
            (.profile(p), "profile__42"), (.gift(from: p, to: p, months: 3, slug: nil, unclaimed: false), "gift"),
            (.story_viewers, "stories__viewers"), (.stories_quality, "stories__quality"),
            (.send_as, "send_as"), (.translations, "translations"),
            (.stories__stealth_mode, "stories__stealth_mode"), (.stories__save_to_gallery, "stories__save_to_gallery"),
            (.channel_boost(p), "channel_boost__42"), (.no_ads, "no_ads"),
            (.recommended_channels, "recommended_channels"), (.last_seen, "last_seen"),
            (.message_privacy, "message_privacy"), (.noforwards, "noforwards"),
            (.saved_tags, "saved_tags"), (.message_effects, "message_effects"),
            (.business, "business"), (.business_intro, "business_intro"),
            (.business_standalone, "business_standalone"), (.folder_tags, "folder_tags"),
            (.upload_limit, "upload_limit"), (.grace_period, "grace_period"),
            (.emoji_status, "emoji_status"), (.todo, "todo"),
            (.ai_compose, "ai_compose"), (.rich_formatting, "rich_formatting"),
            (.limitedGift(Self.sampleGift), "limited_gift"),
        ]
        for (source, expectedValue) in cases {
            XCTAssertEqual(source.value, expectedValue)
        }
        XCTAssertEqual(PremiumBoardingSession.analytics(.business_standalone), .settingsBusiness)
        XCTAssertEqual(PremiumBoardingSession.analytics(.business), .premiumBusiness)
        XCTAssertEqual(PremiumBoardingSession.analytics(.settings), .premiumPromo)
    }

    func testLoomSourceNamesMatchTheEventsTheyReport() throws {
        let legacy: [String: PremiumLogEventsSource] = [
            "settings": .settings, "business": .business, "businessStandalone": .business_standalone,
            "translations": .translations, "messagePrivacy": .message_privacy, "lastSeen": .last_seen,
        ]
        for (name, source) in legacy {
            XCTAssertEqual(PremiumLogEventsSource(loomName: name), source, name)
        }
        for name in ["", "unknown", "no_ads", "Settings"] {
            XCTAssertEqual(PremiumLogEventsSource(loomName: name), .settings, name)
        }
        let renamed: [String: String] = ["storyViewers": "stories__viewers", "storiesQuality": "stories__quality", "storiesStealthMode": "stories__stealth_mode", "storiesSaveToGallery": "stories__save_to_gallery"]
        for (name, source) in PremiumLogEventsSource.loomNames {
            let snake = name.reduce(into: "") { result, c in result += c.isUppercase ? "_" + c.lowercased() : String(c) }
            XCTAssertEqual(source.value, renamed[name] ?? snake, name)
        }
        XCTAssertEqual(Set(PremiumLogEventsSource.loomNames.values.map(\.value)).count, PremiumLogEventsSource.loomNames.count)

        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let pattern = try NSRegularExpression(pattern: #"navigate\.premium\(\s*"([^"]*)"\s*[,)]"#)
        var used: Set<String> = []
        let files = FileManager.default.enumerator(at: packages, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            if file.path.contains("/.build/") { files?.skipDescendants(); continue }
            guard file.pathExtension == "loom", let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { used.insert(String(text[range])) }
            }
        }
        XCTAssertFalse(used.isEmpty)
        for name in used.subtracting(PremiumLogEventsSource.loomNames.keys) where !name.hasPrefix("channelBoost:") {
            guard case let .double_limits(limit) = PremiumLogEventsSource(loomName: name) else { return XCTFail(name) }
            XCTAssertEqual(name, "doubleLimits:" + limit.rawValue)
        }
    }

    func testBusinessPerks() {
        XCTAssertTrue(PremiumValue.business_location.isBusiness)
        XCTAssertTrue(PremiumValue.business_links.isBusiness)
        XCTAssertFalse(PremiumValue.business.isBusiness)
        XCTAssertFalse(PremiumValue.folder_tags.isBusiness)
    }

    func testLimitTypeMetricsAndSubsources() {
        let limits = PremiumLimitConfig(appConfiguration: .defaultValue)
        let rows: [(PremiumLimitController.LimitType, PremiumLogEventsSource.Subsource, Int, Int, Int?)] = [
            (.pin, .dialog_pinned, 5, 10, nil),
            (.pinInArchive, .dialogs_folder_pinned, 100, 200, nil),
            (.savedGifs, .saved_gifs, 25, 200, nil),
            (.publicLink, .channels_public, 5, 10, nil),
            (.folders, .dialog_filters, 10, 20, nil),
            (.faveStickers, .stickers_faved, 5, 200, nil),
            (.chatInFolders, .dialog_filters_chats, 100, 200, nil),
            (.pinInFolders(.root), .dialog_filters_pinned, 100, 200, nil),
            (.channels, .channels, 500, 1000, nil),
            (.caption(512), .caption_length, 1024, 2048, 512),
            (.about(35), .about, 70, 140, 35),
            (.accounts(2), .accounts, 3, 4, 2),
            (.sharedFolders, .communities_joined, 2, 20, nil),
            (.sharedInvites, .community_invites, 3, 100, nil),
            (.uploadFile(1_000_000_000), .upload_max_fileparts, limits.upload_max_fileparts_default, limits.upload_max_fileparts_premium, 1_000_000_000),
        ]
        for (type, sub, rawFree, rawPrem, supplied) in rows {
            XCTAssertEqual(type.subsource, sub)
            XCTAssertEqual(type.eventSource, .double_limits(sub))
            XCTAssertNotNil(premiumLimitNotice(["premium": true, "kind": .string(sub.rawValue), "freeLimit": .int(rawFree)]), sub.rawValue)
            let raw = type.rawLimits(limits)
            XCTAssertEqual(raw.free, rawFree, sub.rawValue)
            XCTAssertEqual(raw.premium, rawPrem, sub.rawValue)
            XCTAssertEqual(type.suppliedCount, supplied, sub.rawValue)
        }
    }

    func testAllBoardingSourcesAndLimitKindsMap() {
        let p = Self.peerId
        let sources: [(PremiumBoardingSource, PremiumLogEventsSource)] = [
            (.settings, .settings), (.noAds, .no_ads), (.gracePeriod, .grace_period),
            (.storyViewers, .story_viewers), (.storiesStealthMode, .stories__stealth_mode),
            (.storiesSaveToGallery, .stories__save_to_gallery), (.premiumStickers, .premium_stickers),
            (.premiumEmoji, .premium_emoji), (.storiesQuality, .stories_quality),
            (.savedTags, .saved_tags), (.messageEffects, .message_effects),
            (.aiCompose, .ai_compose), (.translations, .translations),
            (.noforwards, .noforwards), (.channelBoost(p), .channel_boost(p)),
        ]
        for (source, expected) in sources { XCTAssertEqual(source.logSource, expected) }
        let kinds: [(PremiumLimitKind, PremiumLogEventsSource.Subsource)] = [
            (.pin, .dialog_pinned), (.pinInArchive, .dialogs_folder_pinned), (.savedGifs, .saved_gifs),
            (.folders, .dialog_filters), (.chatInFolders, .dialog_filters_chats), (.pinInFolders(.root), .dialog_filters_pinned),
            (.faveStickers, .stickers_faved), (.publicLink, .channels_public), (.channels, .channels),
            (.uploadFile(12), .upload_max_fileparts), (.caption(1), .caption_length), (.about(1), .about),
            (.accounts(2), .accounts), (.sharedFolders, .communities_joined), (.sharedInvites, .community_invites),
        ]
        for (kind, sub) in kinds { XCTAssertEqual(kind.subsource, sub) }
    }

    func testUnknownSlideDecorationReturnsNil() {
        XCTAssertNil(PremiumFeatureSlideView.decoration("")); XCTAssertNil(PremiumFeatureSlideView.decoration("unknown"))
    }
}
