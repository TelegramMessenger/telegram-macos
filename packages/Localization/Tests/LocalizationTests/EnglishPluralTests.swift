import XCTest
@testable import Localization

final class EnglishPluralTests: XCTestCase {
    private func catalog() throws -> [String: String] {
        let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }

    func testTheBundledCatalogCountsOneOfSomething() throws {
        let english = Language(languageCode: "en", customPluralizationCode: nil, strings: try catalog())
        let language = TelegramLocalization(primaryLanguage: english, secondaryLanguage: nil, localizedName: "English")
        for (key, one, two) in [
            ("Peer.Status.Member_other", "1 member", "2 members"),
            ("Peer.Status.minAgo_other", "last seen 1 minute ago", "last seen 2 minutes ago"),
            ("LastSeen.HoursAgo_other", "last seen 1 hour ago", "last seen 2 hours ago"),
            ("Chat.Poll.TotalVotes1_other", "1 vote", "2 votes"),
            ("FormattedDate.InHours_other", "in 1 hour", "in 2 hours"),
            ("Timer.Days_other", "1 day", "2 days"),
            ("Timer.Weeks_other", "1 week", "2 weeks"),
            ("Star.List.Item.Count_other", "1 Star", "2 Stars"),
            ("DownloadsManager.Control.Title_other", "1 File", "2 Files"),
            ("StorageUsage.KeepMedia.Exceptions_other", "1 exception", "2 exceptions"),
            ("Chat.Confirm.DeleteMessages1_other", "Delete selected message?", "Delete selected messages?"),
        ] {
            XCTAssertEqual(translate(key: key, hash: nil, [1], language: language), one)
            XCTAssertEqual(translate(key: key, hash: nil, [2], language: language), two)
        }
    }
}
