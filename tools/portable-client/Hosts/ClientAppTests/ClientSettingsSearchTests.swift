@testable import ClientApp
import LoomCore
import XCTest

final class ClientSettingsSearchTests: XCTestCase {
    private func words(_ text: String) -> [String] {
        ClientSettingsSearch.words(text).map { String(decoding: ($0.asList ?? []).compactMap { $0.asInt.map(UInt16.init) }, as: UTF16.self) }
    }

    private func settings(_ sample: SampleApp) throws -> Screen { try XCTUnwrap(sample.app.screens["settings"]) }

    private func results(_ sample: SampleApp) throws -> [[String: Value]] {
        try settings(sample).value("results").fields?["items"]?.asList?.compactMap { $0.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } } ?? []
    }

    private func search(_ query: String, _ sample: SampleApp) throws {
        try sample.tap("search")
        sample.type(query)
        try sample.settle("results for \(query)") { try! settings(sample).value("query").asString == query && settings(sample).value("results") != .null }
        sample.draw(3)
    }

    func testWordsAreSplitWithoutCoreFoundation() {
        XCTAssertEqual(words("Two-Step Verification, 2FA"), ["two", "step", "verification", "2fa"])
        XCTAssertEqual(words("Déjà Größe"), ["deja", "große"])
        XCTAssertEqual(words("don't 'quote' l’été"), ["don't", "quote", "l’ete"])
        XCTAssertEqual(words("Уведомления и звук"), ["уведомления", "и", "звук"])
        XCTAssertEqual(words("隐私 Wi-Fi"), ["隐", "私", "wi", "fi"])
        XCTAssertEqual(words(" … "), [])
    }

    func testAResultOpensItsPageAndIsRemembered() throws {
        let sample = try SampleApp(self)
        try search("blocked", sample)
        let id = try XCTUnwrap(results(sample).first?["id"]?.asString)
        try sample.open(id, "Blocked Users")
        sample.app.main?.pages.clear()
        sample.draw(3)
        XCTAssertEqual(Desktop.back?(), true)
        sample.draw(3)
        try sample.tap("search")
        try sample.settle("recent searches") { try! !(settings(sample).value("recentOrder").asList ?? []).isEmpty }
        XCTAssertEqual(try settings(sample).value("recentOrder").asList, [.string(id)])
        try sample.settle("the Clear button") { sample.shows("clear") }
        let clear = try XCTUnwrap(sample.element("clear"))
        try settings(sample).runtime.perform(action: XCTUnwrap(clear.style.onTap), on: clear, directInput: true)
        try sample.settle("no recent searches") { try! (settings(sample).value("recentOrder").asList ?? []).isEmpty }
    }

    func testAClickOnAResultWaitsForTheRelease() throws {
        let sample = try SampleApp(self), window = try XCTUnwrap(sample.app.window)
        try search("blocked", sample)
        func click(_ id: String) throws {
            try sample.settle(id) { sample.shows(id) }
            let area = try XCTUnwrap(sample.area(id)), point = CGPoint(x: area.midX, y: area.midY)
            window.down(point, button: 0, clicks: 1, modifiers: 0)
            sample.draw(3)
            window.up(point, button: 0, clicks: 1, modifiers: 0)
            sample.draw(3)
        }
        let id = try XCTUnwrap(results(sample).first?["id"]?.asString)
        try click(id)
        try sample.settle("Blocked Users") { sample.title == "Blocked Users" }
        XCTAssertTrue(try settings(sample).value("searching").isTruthy)
        sample.app.main?.pages.clear()
        sample.draw(3)
        XCTAssertEqual(Desktop.back?(), true)
        sample.draw(3)
        XCTAssertFalse(try settings(sample).value("searching").isTruthy)
        try sample.tap("search")
        try click(id)
        try sample.settle("Blocked Users again") { sample.title == "Blocked Users" }
    }

    func testAClickBesideTheResultsReachesNoSetting() throws {
        let sample = try SampleApp(self), window = try XCTUnwrap(sample.app.window)
        try sample.settle("the rows") { sample.shows("privacy") }
        let row = try XCTUnwrap(sample.area("privacy")), point = CGPoint(x: row.midX, y: row.midY)
        try search("passcode", sample)
        sample.draw(30)
        window.down(point, button: 0, clicks: 1, modifiers: 0)
        window.up(point, button: 0, clicks: 1, modifiers: 0)
        sample.draw(3)
        XCTAssertNil(sample.page)
        XCTAssertEqual(sample.dialog, "")
    }

    func testOnlyPagesOfTheClientAreFound() throws {
        let sample = try SampleApp(self)
        try search("passcode", sample)
        XCTAssertTrue(try results(sample).isEmpty)
        let catalog = try XCTUnwrap(first(sample.app.main!.pages.settingsCatalog("all")))
        let entries = catalog.fields?["items"]?.asList ?? []
        XCTAssertGreaterThan(entries.count, 60)
        XCTAssertEqual(Set(entries.compactMap { $0.fields?["id"]?.asString }).count, entries.count)
        let icons = Set(entries.compactMap { $0.fields?["icon"]?.asString })
        XCTAssertEqual(icons, ["profile", "proxy", "stickers", "notifications", "privacy", "data", "appearance", "language", "general", "support", "faq"])
    }

    func testEveryPageThatIsFoundOpens() throws {
        let sample = try SampleApp(self), pages = try XCTUnwrap(sample.app.main?.pages)
        try search("a", sample)
        let entries = try XCTUnwrap(first(pages.settingsCatalog("all"))?.fields?["items"]?.asList)
        let routes = entries.compactMap { entry in entry.fields?["id"]?.asString.flatMap { id in pages.search?.route(id).map { (id, $0) } } }
        XCTAssertEqual(routes.count, entries.count)
        for (id, route) in routes where ["screen", "account", "category", "selective", "twoStep"].contains(route["kind"]?.asString) {
            pages.clear()
            sample.draw()
            XCTAssertNil(sample.page)
            _ = try settings(sample).send("searchOpen", [.string(id)])
            sample.draw()
            XCTAssertNotNil(sample.page, "\(route)")
            XCTAssertEqual(sample.dialog, "", "\(route)")
        }
    }
}
