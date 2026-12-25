import InputDataUI
import Localization
import LoomCompiler
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class LoomScreenLanguageTests: XCTestCase {
    func testAnOpenPageFollowsTheStoredLanguage() throws {
        UITestBootstrap.install()
        initializeAccountManagement()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screen-language-" + UUID().uuidString)
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                   accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
        let language = AppLanguage(in: folder), following = language.follow(accounts)
        defer {
            following.dispose()
            language.apply(PreparedUILocalization(Self.settings("en", [])))
            try? FileManager.default.removeItem(at: folder)
        }
        let document = try LoomCompiler.compile("""
        VStack {
            Text(l10n("Test.Title"))
            Text(l10nPlural("Test.Chats", 3))
        }
        """)
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        context.format = { Value.localized($0, $1) }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: LoomUIEnvironment { context })
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let page = try XCTUnwrap(screen.loomView)
        func shows(_ texts: [String], line: UInt = #line) {
            let end = Date(timeIntervalSinceNow: 10)
            while page.runtime.root.children.map(\.style.text) != texts, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            XCTAssertEqual(page.runtime.root.children.map(\.style.text), texts, line: line)
        }
        for (settings, texts) in [(Self.settings("ru", ["Настройки", "чата", "чаты"]), ["Настройки", "чата"]), (Self.settings("ar", ["الإعدادات", "قليل", "آخر"]), ["الإعدادات", "قليل"]),
                                  (Self.settings("en", ["Settings", "", "chats"]), ["Settings", "chats"])] {
            _ = accounts.transaction { $0.updateSharedData(SharedDataKeys.localizationSettings) { _ in PreferencesEntry(settings) } }.start()
            shows(texts)
        }
    }

    private static func settings(_ code: String, _ texts: [String]) -> LocalizationSettings {
        let entries: [LocalizationEntry] = texts.isEmpty ? [] : [.string(key: "Test.Title", value: texts[0]), .pluralizedString(key: "Test.Chats", zero: nil, one: nil, two: nil, few: texts[1], many: nil, other: texts[2])]
        return LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: 1, entries: entries), customPluralizationCode: nil), secondaryComponent: nil)
    }
}
