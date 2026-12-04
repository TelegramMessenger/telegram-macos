import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-063):
// - title Telegram.LanguageViewController, analytics screen settings.language
// - list source: localizationListState preferences, base app settings, appearance language and account premium (LanguageLoomLibrary language.list)
// - spinner until any saved or official pack is known
// - saved packs not present among official packs are listed first; the search does not filter them
// - official packs follow behind a search field, filtered by title or localized title, case-insensitive
// - a search with no official match shows the empty search state
// - the current interface language is checked, the downloading pack shows a spinner
// - tapping another pack downloads and applies it (downloadAndApplyLocalization), replacing an in-flight one and clearing the spinner on completion or error; tapping the current pack does nothing
// - only saved packs have a context menu with a destructive Delete item
// - Delete asks Language.RemovePack first and removes the pack (removeSavedLocalization) only when confirmed
// - Do Not Translate shows the excluded languages (base interface language when none) and opens a checked menu of languages on click
// - picking a language in that menu toggles it in BaseApplicationSettings.doNotTranslate
// - Translate Chats switch toggles BaseApplicationSettings.translateChats for premium users
// - for non-premium users the switch shows Language.TranslateMessages.Channel.Premium, and its callback opens Premium boarding (translations)
// - the footer link opens Premium boarding (translations)
// - the translation deep link (do_not_translate) reveals the Do Not Translate row once

final class LanguageFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.language.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
    }

    private func inside(_ runtime: LoomRuntime, _ id: String, _ match: (Element) -> Bool) -> [Element] {
        guard let row = elements(runtime, { $0.style.id == id }).first else { return [] }
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(row)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try element(runtime, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        settle(runtime)
    }

    private func rightClick(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try element(runtime, id)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        settle(runtime)
    }

    private func settle(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    private static func pack(_ code: String, _ title: String, _ localized: String) -> Value {
        .record(["code": .string(code), "title": .string(title), "localized": .string(localized)])
    }

    private static func list(saved: [Value] = [pack("custom", "Custom", "My pack")], current: String = "en", loading: String = "", premium: Bool = true, translateChats: Bool = false) -> Value {
        .record([
            "ready": .bool(true),
            "current": .string(current),
            "loading": .string(loading),
            "saved": .list(saved),
            "official": .list([pack("en", "English", "English"), pack("de", "German", "Deutsch"), pack("es", "Spanish", "Español")]),
            "translateChats": .bool(translateChats),
            "premium": .bool(premium),
            "ignoreTitle": .string("English"),
            "codes": .list([
                .record(["id": .string("en"), "title": .string("English"), "checked": .bool(true)]),
                .record(["id": .string("de"), "title": .string("German"), "checked": .bool(false)]),
            ]),
        ])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var value: Value = .null
        var menu: ([LoomMenuItem], (Value) -> Void)?
        var confirmRemoval: (() -> Void)?
        var dismissPremiumNotice: (() -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("language.list") { [unowned self] _, _, update in
                self.push = update
                if self.value != .null { update(self.value) }
                return {}
            }
            for name in ["change", "remove", "doNotTranslate"] {
                libraries.implementAction("language." + name) { [unowned self] args, _ in self.calls.append(name + ":" + args[0].text) }
            }
            libraries.implementAction("language.toggleTranslateChats") { [unowned self] _, _ in
                self.calls.append("toggleTranslateChats")
            }
            libraries.implementAction("navigate.premium") { [unowned self] args, _ in
                self.calls.append("premium:" + args[0].text + ":" + args[1].text)
            }
            libraries.implementAction("ui.reveal") { [unowned self] args, _ in
                self.calls.append("reveal:" + args[0].text)
            }
            for name in ["pass", "unfocus"] {
                libraries.implementAction("ui." + name) { [unowned self] _, _ in self.calls.append(name) }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
            }
            libraries.implementAction("ui.choose") { [unowned self] args, call in
                self.calls.append("choose " + args[1].text)
                XCTAssertEqual(args[2], .string(""))
                self.confirmRemoval = { call.send(args[0].text, [.int(0)]) }
            }
            libraries.implementAction("ui.alert") { [unowned self] args, call in
                self.calls.append("alert " + args[0].text)
                self.dismissPremiumNotice = { call.send(args[2].text, []) }
            }

        }
    }

    private func runtime(_ h: Harness, focus: String = "") throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.language")
        XCTAssertEqual(doc.meta["autoFocus"], .bool(false))
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        let runtime = LoomRuntime(document: doc, initialState: ["focus": .string(focus)], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testDeepLinkRevealsDoNotTranslateOnce() throws {
        let h = Harness()
        let runtime = try runtime(h, focus: "doNotTranslate")
        _ = runtime.handle("appear")
        settle(runtime)
        _ = runtime.handle("appear")
        settle(runtime)
        XCTAssertEqual(h.calls, ["reveal:doNotTranslate"])
        XCTAssertEqual(runtime.value(of: "focus"), .string(""))
    }

    func testSpinnerUntilThePacksLoad() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats"])
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 1)
        h.push?(Self.list())
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "pack.custom", "search", "pack.en", "pack.de", "pack.es"])
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 0)
    }

    func testCurrentPackIsCheckedAndTheDownloadingOneSpins() throws {
        let h = Harness()
        h.value = Self.list(current: "en", loading: "de")
        let runtime = try runtime(h)
        XCTAssertEqual(inside(runtime, "pack.en", { $0.style.accessibilityRole == "radioButton" && $0.style.accessibilityValue == .bool(true) }).count, 1)
        XCTAssertEqual(inside(runtime, "pack.es", { $0.style.accessibilityRole == "radioButton" && $0.style.accessibilityValue == .bool(true) }).count, 0)
        XCTAssertEqual(inside(runtime, "pack.de", { $0.kind == .spinner }).count, 1)
        XCTAssertEqual(inside(runtime, "pack.de", { $0.kind == .text }).map { $0.style.text }, ["German", "Deutsch"])
        try tap(runtime, "pack.en")
        XCTAssertTrue(h.calls.isEmpty)
        try tap(runtime, "pack.es")
        XCTAssertEqual(h.calls, ["change:es"])
        h.push?(Self.list(current: "es"))
        XCTAssertEqual(inside(runtime, "pack.es", { $0.style.accessibilityRole == "radioButton" && $0.style.accessibilityValue == .bool(true) }).count, 1)
        XCTAssertTrue(inside(runtime, "pack.de", { $0.kind == .spinner }).isEmpty)
    }

    func testWithoutSavedPacksTheOfficialCardComesRightAfterTheTranslateSection() throws {
        let h = Harness()
        h.value = Self.list(saved: [])
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "search", "pack.en", "pack.de", "pack.es"])
    }

    func testSearchFiltersOfficialPacksByEitherTitleAndShowsTheEmptyState() throws {
        let h = Harness()
        h.value = Self.list()
        let runtime = try runtime(h)
        runtime.set("query", .string("DEUT"))
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "pack.custom", "search", "pack.de"])
        runtime.set("query", .string("span"))
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "pack.custom", "search", "pack.es"])
        XCTAssertEqual(elements(runtime, { $0.kind == .image && $0.style.image == "icon.emptySearch" }).count, 0)
        runtime.set("query", .string("zzz"))
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "pack.custom", "search"])
        XCTAssertEqual(elements(runtime, { $0.kind == .image && $0.style.image == "icon.emptySearch" }).count, 1)
        runtime.set("query", .string(""))
        XCTAssertEqual(ids(runtime), ["doNotTranslate", "translateChats", "pack.custom", "search", "pack.en", "pack.de", "pack.es"])
    }

    func testEscapeClearsSearchOnlyWhileItsEditorHasFocus() throws {
        let h = Harness()
        h.value = Self.list()
        let runtime = try runtime(h)
        runtime.set("query", .string("span"))
        _ = runtime.handle("key", [.string("escape")])
        settle(runtime)
        XCTAssertEqual(runtime.value(of: "query"), .string("span"))
        XCTAssertEqual(h.calls, ["pass"])

        runtime.set("searchResponding", .bool(true))
        _ = runtime.handle("key", [.string("escape")])
        settle(runtime)
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(h.calls, ["pass", "unfocus"])
    }

    func testDoNotTranslateMenuMarksTheChosenLanguages() throws {
        let h = Harness()
        h.value = Self.list()
        let runtime = try runtime(h)
        XCTAssertEqual(inside(runtime, "doNotTranslate", { $0.kind == .text }).map { $0.style.text }, ["Language.TranslateMessages.DoNotTranslate", "English"])
        XCTAssertEqual(inside(runtime, "doNotTranslate", { $0.style.text == "English" }).first?.style.lineLimit, 1)
        try tap(runtime, "doNotTranslate")
        let menu = try XCTUnwrap(h.menu)
        XCTAssertEqual(menu.0.map { $0.title }, ["English", "German"])
        XCTAssertEqual(menu.0.map(\.checked), [true, false])
        menu.1(.string("de"))
        settle(runtime)
        XCTAssertEqual(h.calls, ["doNotTranslate:de"])
        h.menu = nil
        try rightClick(runtime, "doNotTranslate")
        XCTAssertEqual(h.menu?.0.map { $0.title }, ["English", "German"])
    }

    func testTranslateChatsTogglesForPremiumAndOffersPremiumOtherwise() throws {
        let h = Harness()
        h.value = Self.list(premium: true)
        let runtime = try runtime(h)
        try tap(runtime, "translateChats")
        XCTAssertEqual(h.calls, ["toggleTranslateChats"])
        h.push?(Self.list(translateChats: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), Self.list(translateChats: true))
        h.calls = []
        h.push?(Self.list(premium: false))
        try tap(runtime, "translateChats")
        XCTAssertEqual(h.calls, ["alert Language.TranslateMessages.Channel.Premium"])
        try XCTUnwrap(h.dismissPremiumNotice)()
        settle(runtime)
        XCTAssertEqual(h.calls, ["alert Language.TranslateMessages.Channel.Premium", "premium:translations:true"])
        h.calls = []
        let footer = try XCTUnwrap(elements(runtime, { $0.kind == .text && $0.style.text == "Language.TranslateMessages.Channel.Info" }).first)
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [.string("")])
        settle(runtime)
        XCTAssertEqual(h.calls, ["premium:translations:true"])
    }

    func testOnlySavedPacksOfferDeleteAndItAsksFirst() throws {
        let h = Harness()
        h.value = Self.list()
        let runtime = try runtime(h)
        try rightClick(runtime, "pack.custom")
        let menu = try XCTUnwrap(h.menu)
        XCTAssertEqual(menu.0.map { $0.title }, ["Message.Context.Delete"])
        XCTAssertEqual(menu.0.first?.destructive, true)
        XCTAssertEqual(menu.0.first?.icon, "menu_delete")
        menu.1(.string("custom"))
        settle(runtime)
        XCTAssertEqual(h.calls, ["choose Language.RemovePack"])
        try XCTUnwrap(h.confirmRemoval)()
        settle(runtime)
        XCTAssertEqual(h.calls, ["choose Language.RemovePack", "remove:custom"])
        XCTAssertEqual(runtime.value(of: "removing"), .string(""))
        h.push?(Self.list(saved: []))
        XCTAssertFalse(ids(runtime).contains("pack.custom"))
        h.menu = nil
        try rightClick(runtime, "pack.en")
        XCTAssertNil(h.menu)
    }

    func testCancelledRemovalKeepsThePack() throws {
        let h = Harness()
        h.value = Self.list()
        let runtime = try runtime(h)
        try rightClick(runtime, "pack.custom")
        try XCTUnwrap(h.menu).1(.string("custom"))
        settle(runtime)
        XCTAssertEqual(h.calls, ["choose Language.RemovePack"])
        XCTAssertEqual(runtime.value(of: "removing"), .string("custom"))
        XCTAssertTrue(ids(runtime).contains("pack.custom"))
    }

    func testTappingAPackWhileAnotherDownloadsStartsTheNewOne() throws {
        let h = Harness()
        h.value = Self.list(current: "en", loading: "de")
        let runtime = try runtime(h)
        try tap(runtime, "pack.custom")
        XCTAssertEqual(h.calls, ["change:custom"])
        h.push?(Self.list(current: "en", loading: "custom"))
        XCTAssertEqual(inside(runtime, "pack.custom", { $0.kind == .spinner }).count, 1)
        XCTAssertTrue(inside(runtime, "pack.de", { $0.kind == .spinner }).isEmpty)
    }
}
