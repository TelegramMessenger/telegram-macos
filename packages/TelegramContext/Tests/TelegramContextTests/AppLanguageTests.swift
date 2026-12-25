import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class AppLanguageTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("app-language-" + UUID().uuidString)
    private var file: URL { ColdStartStrings.fileURL(in: folder) }
    private let russian = AppLanguageTests.settings("ru", "Отмена", ["Настройки", nil, "чат", nil, "чата", "чатов", "чаты"])
    private let arabic = AppLanguageTests.settings("ar", "إلغاء", ["الإعدادات", "صفر", "واحد", "اثنان", "قليل", "كثير", "آخر"])
    private let english = ColdStartStrings.englishLocalizationSettings

    private static func settings(_ code: String, _ cancel: String, _ texts: [String?]) -> LocalizationSettings {
        LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: 1, entries: [
            .string(key: "Alert.Cancel", value: cancel), .string(key: "Test.Title", value: texts[0] ?? ""),
            .pluralizedString(key: "Test.Chats", zero: texts[1], one: texts[2], two: texts[3], few: texts[4], many: texts[5], other: texts[6] ?? ""),
        ]), customPluralizationCode: nil), secondaryComponent: nil)
    }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDown() {
        applyUILocalization(english)
        try? FileManager.default.removeItem(at: folder)
    }

    private func waitUntil(line: UInt = #line, _ condition: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 10)
        while !condition(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(condition(), line: line)
    }

    private func accounts() -> AccountManager<TelegramAccountManagerTypes> {
        initializeAccountManagement()
        return AccountManager(basePath: folder.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                              accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
    }

    private func store(_ settings: LocalizationSettings, in accounts: AccountManager<TelegramAccountManagerTypes>) {
        _ = accounts.transaction { $0.updateSharedData(SharedDataKeys.localizationSettings) { _ in PreferencesEntry(settings) } }.start()
    }

    private func assertShown(_ settings: LocalizationSettings, line: UInt = #line) {
        let strings = settings == english ? NativeLocalization("Alert.Cancel") : settings == russian ? "Отмена" : "إلغاء"
        XCTAssertEqual(_NSLocalizedString("Alert.Cancel"), strings, line: line)
    }

    private func chats(_ counts: Int...) -> [String] {
        let key = "Test.Chats"
        return counts.map { translate(key: key + "_other", [$0]) }
    }

    private func keepStrings() throws -> Data {
        AppLanguage(in: folder).apply(PreparedUILocalization(russian))
        waitUntil { FileManager.default.fileExists(atPath: file.path) }
        applyUILocalization(english)
        return try Data(contentsOf: file)
    }

    func testTheStoredLanguageIsShownAndEveryChangeIsFollowed() {
        let accounts = accounts(), language = AppLanguage(in: folder)
        var titles: [String] = []
        store(russian, in: accounts)
        let page = languageSignal.start(next: { _ in titles.append(_NSLocalizedString("Test.Title")) }), following = language.follow(accounts)
        defer { [page, following].forEach { $0.dispose() } }
        waitUntil { titles.last == "Настройки" }
        XCTAssertEqual(chats(1, 2, 5, 11, 21, 104), ["чат", "чата", "чатов", "чатов", "чат", "чата"])
        store(arabic, in: accounts)
        waitUntil { titles.last == "الإعدادات" }
        XCTAssertEqual(chats(0, 1, 2, 3, 11, 100), ["صفر", "واحد", "اثنان", "قليل", "كثير", "آخر"])
        waitUntil { FileManager.default.fileExists(atPath: file.path) }
        store(english, in: accounts)
        waitUntil { titles.last == "Test.Title" }
        waitUntil { !FileManager.default.fileExists(atPath: file.path) }
        XCTAssertEqual(appCurrentLanguage.languageCode, "en")
    }

    func testALanguageThatTheLaunchHasShownIsNotShownTwice() throws {
        _ = try keepStrings()
        let accounts = accounts(), launch = LaunchLocalization(PreferencesEntry(russian))
        var changes = 0, shown: [String] = []
        let language = AppLanguage(in: folder) { changes += 1 }
        store(russian, in: accounts)
        language.apply(launch.settings.map(PreparedUILocalization.init))
        let page = languageSignal.start(next: { shown.append($0.languageCode) }), following = language.follow(accounts, after: launch)
        defer { [page, following].forEach { $0.dispose() } }
        store(arabic, in: accounts)
        waitUntil { shown.last == "ar" }
        XCTAssertEqual(shown, ["ru", "ar"])
        XCTAssertEqual(changes, 2)
    }

    func testTheFirstStringsNeedNoAccountsAndLeaveWithTheLanguage() throws {
        _ = try keepStrings()
        let language = AppLanguage(in: folder)
        assertShown(russian)
        XCTAssertEqual(_NSLocalizedString("Test.Title"), "Test.Title")
        let following = language.follow(accounts())
        defer { following.dispose() }
        waitUntil { appCurrentLanguage.languageCode == "en" }
        assertShown(english)
        waitUntil { !FileManager.default.fileExists(atPath: file.path) }
    }

    func testADamagedLargeOrForeignFileIsIgnored() throws {
        let kept = try keepStrings(), text = String(decoding: kept, as: UTF8.self)
        let files = [Data(), kept.dropLast(), kept + Data(repeating: 0x20, count: ColdStartStrings.maxFileSize), Data(text.replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8),
                     Data(text.replacingOccurrences(of: "Alert.Cancel", with: "Test.Title").utf8)]
        for (index, data) in files.enumerated() {
            XCTAssertNotEqual(data, kept)
            try data.write(to: file)
            _ = AppLanguage(in: folder)
            XCTAssertEqual(appCurrentLanguage.languageCode, "en", "\(index)")
        }
        try Data(text.replacingOccurrences(of: #""strings":{"#, with: #""strings":{"Test.Title":"foreign","#).utf8).write(to: file)
        _ = AppLanguage(in: folder)
        assertShown(russian)
        XCTAssertEqual(_NSLocalizedString("Test.Title"), "Test.Title")
    }

    func testALinkInPlaceOfTheFileIsRefused() throws {
        _ = try keepStrings()
        let target = folder.appendingPathComponent("target")
        try FileManager.default.moveItem(at: file, to: target)
        guard (try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)) != nil else { throw XCTSkip("No symbolic links here") }
        XCTAssertNotNil(try? Data(contentsOf: file))
        _ = AppLanguage(in: folder)
        assertShown(english)
    }
}
