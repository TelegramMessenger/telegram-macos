import Localization
import TelegramCore
import TelegramUtils
import XCTest

#if DEBUG
final class SavedMessagesTextTests: XCTestCase {
    private func install(_ code: String, _ entries: [LocalizationEntry], english: String) throws {
        applyUILocalization(.init(primaryComponent: .init(languageCode: code, localizedName: code, localization: .init(version: 1, entries: entries), customPluralizationCode: nil), secondaryComponent: nil))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(english.utf8).write(to: file)
        XCTAssertNotNil(reloadEnglishCatalog(from: file))
        try FileManager.default.removeItem(at: file)
    }

    func testMatchesTheAppLanguageAndEnglishInAnyCase() throws {
        defer { XCTAssertNoThrow(try install("en", [], english: "{}")) }
        try install("ru", [.string(key: "Peer.SavedMessages", value: "Избранное")], english: "\"Peer.SavedMessages\" = \"Saved Messages\";")
        XCTAssertEqual(["изб", "Избранное", "saved", "SAVED MESSAGES", "peer.", "messages"].map(\.isSavedMessagesText), [true, true, true, true, false, false])
    }
}
#endif
