import AccountTestSupport
import InputDataUI
import Localization
import LoomTools
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class LoomScreenLanguageTests: XCTestCase {
    func testAnOpenPageFollowsTheStoredLanguage() throws {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screen-language-" + UUID().uuidString)
        let accounts = OfflineAccount.manager(at: folder.path)
        let language = AppLanguage(in: folder), following = language.follow(accounts)
        defer {
            following.dispose()
            language.apply(PreparedUILocalization(Self.settings("en", [])))
            try? FileManager.default.removeItem(at: folder)
        }
        let source = LoomScreenSource.screen(id: "test.language", bundled: """
        VStack {
            Text(l10n("Test.Title"))
            Text(l10nPlural("Test.Chats", 3))
        }
        """)
        var context = LoomUIContext(theme: .light, localize: _NSLocalizedString)
        context.format = { Value.localized($0, $1) }
        let screen = try LoomScreenController(source, environment: LoomUIEnvironment { context })
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let page = try XCTUnwrap(screen.platformView)
        func shows(_ texts: [String], line: UInt = #line) {
            wait(10) { page.elements(where: { $0.kind == .text }).map(\.style.text) == texts }
            XCTAssertEqual(page.elements(where: { $0.kind == .text }).map(\.style.text), texts, line: line)
        }
        for (settings, texts) in [(Self.settings("ru", ["Настройки", "чата", "чаты"]), ["Настройки", "чата"]), (Self.settings("ar", ["الإعدادات", "قليل", "آخر"]), ["الإعدادات", "قليل"]),
                                  (Self.settings("en", ["Settings", "", "chats"]), ["Settings", "chats"])] {
            _ = accounts.transaction { $0.updateSharedData(SharedDataKeys.localizationSettings) { _ in EnginePreferencesEntry(settings) } }.start()
            shows(texts)
        }
    }

    func testAnOpenPageFollowsTheTimeZone() throws {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let previous = NSTimeZone.default
        defer {
            NSTimeZone.default = previous
            NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Phoenix"))
        let source = LoomScreenSource.screen(id: "test.timezone", bundled: "Text(formatDatePattern(1600000000, \"HH:mm\"))")
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.timeZone = NSTimeZone.default
            return context
        }
        let screen = try LoomScreenController(source, environment: environment)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let embedded = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: CGRect(x: 0, y: 0, width: 300, height: 400)))
        let pages = [try XCTUnwrap(screen.platformView), embedded.platformView]
        XCTAssertEqual(pages.map { $0.elements(where: { $0.kind == .text }).map(\.style.text) }, [["05:26"], ["05:26"]])
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(pages.map { $0.elements(where: { $0.kind == .text }).map(\.style.text) }, [["21:26"], ["21:26"]])
    }

    private static func settings(_ code: String, _ texts: [String]) -> LocalizationSettings {
        let entries: [LocalizationEntry] = texts.isEmpty ? [] : [.string(key: "Test.Title", value: texts[0]), .pluralizedString(key: "Test.Chats", zero: nil, one: nil, two: nil, few: texts[1], many: nil, other: texts[2])]
        return LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: 1, entries: entries), customPluralizationCode: nil), secondaryComponent: nil)
    }
}
