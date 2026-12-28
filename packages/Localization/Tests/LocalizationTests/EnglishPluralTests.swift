import XCTest
@testable import Localization

extension XCTestCase {
    func englishCatalog() throws -> [String: String] {
        let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }
}

final class EnglishPluralTests: XCTestCase {
    func testTheBundledCatalogCountsOneOfSomething() throws {
        let english = Language(languageCode: "en", customPluralizationCode: nil, strings: try englishCatalog())
        let language = TelegramLocalization(primaryLanguage: english, secondaryLanguage: nil, localizedName: "English")
        for (key, one, two) in [
            ("Peer.Status.Member_other", "1 member", "2 members"), ("Peer.Status.minAgo_other", "last seen 1 minute ago", "last seen 2 minutes ago"),
            ("LastSeen.HoursAgo_other", "last seen 1 hour ago", "last seen 2 hours ago"), ("Chat.Poll.TotalVotes1_other", "1 vote", "2 votes"),
            ("FormattedDate.InHours_other", "in 1 hour", "in 2 hours"), ("Timer.Days_other", "1 day", "2 days"),
            ("Timer.Weeks_other", "1 week", "2 weeks"), ("Star.List.Item.Count_other", "1 Star", "2 Stars"),
            ("DownloadsManager.Control.Title_other", "1 File", "2 Files"), ("StorageUsage.KeepMedia.Exceptions_other", "1 exception", "2 exceptions"),
            ("Chat.Confirm.DeleteMessages1_other", "Delete selected message?", "Delete selected messages?"),
            ("ShareFolder.Header.Title_other", "1 CHAT SELECTED", "2 CHATS SELECTED"), ("ChatList.Filter.InviteLink.Desc_other", "includes 1 chat", "includes 2 chats"),
            ("GlobalSearch.Empty.Desc.Remaining_other", "1 free search remaining today", "2 free searches remaining today"),
            ("GlobalSearch.Empty.Info.LimitReached_other", "You can make up to 1 search query per day.", "You can make up to 2 search queries per day."),
            ("ChannelBoost.UnblockText.Group.Full_other", "Boost the group **1** time to remove messaging restrictions.", "Boost the group **2** times to remove messaging restrictions."),
            ("ChannelBoost.UnblockSlowmode.Group.Full_other", "Boost the group **1** time to remove slow mode restrictions.", "Boost the group **2** times to remove slow mode restrictions."),
        ] {
            XCTAssertEqual(translate(key: key, hash: nil, [1], language: language), one)
            XCTAssertEqual(translate(key: key, hash: nil, [2], language: language), two)
        }
    }
}
