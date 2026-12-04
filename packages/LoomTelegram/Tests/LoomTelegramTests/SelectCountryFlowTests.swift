import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class SelectCountryFlowTests: XCTestCase {
    private final class Calls {
        var countries: ((Value) -> Void)?
        var requests: [[Value]] = []
        var results: [[Value]] = []
        var cancellations = 0
    }

    private struct CountryFixture {
        let source: Value
        let selection: Value
    }

    private func country(_ id: String, _ name: String, code: String, localizedName: String? = nil,
                         flag: String = "", hidden: Bool = false) -> CountryFixture {
        let fields: [String: Value] = [
            "id": .string(id),
            "name": .string(name),
            "localizedName": localizedName.map(Value.string) ?? .null,
            "hidden": .bool(hidden),
            "countryCodes": .list([.record(["code": .string(code), "prefixes": .list([.string("42")]), "patterns": .list([.string("XXX XXX")])])]),
        ]
        let title = flag.isEmpty ? name : "\(flag) \(name)"
        return CountryFixture(source: .record(fields.merging(["flag": .string(flag)]) { _, field in field }),
                              selection: .record(fields.merging(["title": .string(title)]) { _, field in field }))
    }

    private func screen(_ calls: Calls, selected: [Value], limit: Int) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SelectCountryUI/Sources/SelectCountryUI/Loom/app.country_picker.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("countryPicker.countries") { args, _, update in
            calls.requests.append(args)
            calls.countries = update
            return {
                calls.cancellations += 1
                calls.countries = nil
            }
        }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "SelectCountries.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("SelectCountries.OK"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["analytics"], .string("app.country_picker"))
        let runtime = LoomRuntime(document: document, initialState: ["selected": .list(selected), "limit": .int(limit)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func row(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.row(id, in: $0) }.first
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(row(id, in: runtime.root))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    func testTogglingAndSavingPreserveSelectionOrderAcrossSourceUpdates() throws {
        let calls = Calls()
        let canada = country("CA", "Canada", code: "1")
        let updatedCanada = country("CA", "Canada", code: "1", localizedName: "Le Canada")
        let japan = country("JP", "Japan", code: "81", flag: "🇯🇵")
        let brazil = country("BR", "Brazil", code: "55", flag: "🇧🇷")
        let hiddenBrazil = country("BR", "Brazil", code: "55", flag: "🇧🇷", hidden: true)
        let runtime = try screen(calls, selected: [canada.selection], limit: 2)
        XCTAssertEqual(calls.requests, [[]])
        XCTAssertNil(row("CA", in: runtime.root))

        try XCTUnwrap(calls.countries)(.list([hiddenBrazil.source, canada.source, japan.source]))
        _ = runtime.flush()
        XCTAssertNil(row("BR", in: runtime.root))
        XCTAssertTrue(runtime.handle("open", [.string("BR")]))
        XCTAssertEqual(runtime.value(of: "selected"), .list([canada.selection]))
        try tap("JP", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), .list([canada.selection, japan.selection]))

        try XCTUnwrap(calls.countries)(.list([brazil.source, updatedCanada.source, japan.source]))
        _ = runtime.flush()
        XCTAssertTrue(try XCTUnwrap(row("BR", in: runtime.root)).style.disabled)
        try tap("BR", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), .list([canada.selection, japan.selection]))

        try tap("CA", in: runtime)
        XCTAssertFalse(try XCTUnwrap(row("BR", in: runtime.root)).style.disabled)
        try tap("BR", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [[.list([japan.selection, brazil.selection])]])
        XCTAssertEqual(runtime.value(of: "selected"), .list([japan.selection, brazil.selection]))
    }

    func testOverLimitSelectionCanOnlyShrinkUntilBelowLimit() throws {
        let calls = Calls()
        let canada = country("CA", "Canada", code: "1")
        let japan = country("JP", "Japan", code: "81")
        let brazil = country("BR", "Brazil", code: "55")
        let runtime = try screen(calls, selected: [canada.selection, japan.selection], limit: 1)
        try XCTUnwrap(calls.countries)(.list([brazil.source, canada.source, japan.source]))
        _ = runtime.flush()

        try tap("BR", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), .list([canada.selection, japan.selection]))
        try tap("CA", in: runtime)
        try tap("BR", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), .list([japan.selection]))
        try tap("JP", in: runtime)
        try tap("BR", in: runtime)
        XCTAssertEqual(runtime.value(of: "selected"), .list([brazil.selection]))
        XCTAssertTrue(calls.results.isEmpty)
        runtime.stopSources()
        XCTAssertEqual(calls.cancellations, 1)
    }

    func testSavingWithNoCountriesLoadedReturnsTheEmptySelection() throws {
        let calls = Calls()
        let runtime = try screen(calls, selected: [], limit: 10)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [[.list([])]])
        XCTAssertEqual(runtime.value(of: "selected"), .list([]))
    }

    func testLegacyRowOrderCheckboxStatesAndLimitDisabling() throws {
        let au = country("AU", "Australia", code: "61", flag: "🇦🇺")
        let br = country("BR", "Brazil", code: "55", flag: "🇧🇷")
        let ca = country("CA", "Canada", code: "1", flag: "🇨🇦")
        let jp = country("JP", "Japan", code: "81", flag: "🇯🇵")
        let all = [au.source, br.source, ca.source, jp.source]

        let atLimitCalls = Calls()
        let atLimit = try screen(atLimitCalls, selected: [ca.selection, jp.selection], limit: 2)
        try XCTUnwrap(atLimitCalls.countries)(.list(all))
        _ = atLimit.flush()
        var texts: [String] = []
        var ids: [String] = []
        var checkboxes: [Element] = []
        atLimit.root.forEachDescendant { element in
            if !element.style.id.isEmpty { ids.append(element.style.id) }
            if element.kind == .text { texts.append(element.style.text) }
            if element.kind == .image && element.style.image == "icon.chatToggleUnselected" { checkboxes.append(element) }
        }
        XCTAssertEqual(ids, ["AU", "BR", "CA", "JP"])
        XCTAssertEqual(texts, ["🇦🇺 Australia", "🇧🇷 Brazil", "🇨🇦 Canada", "🇯🇵 Japan"])
        XCTAssertEqual(checkboxes.map(\.style.checkmark), Array(repeating: "icon.chatToggleSelected", count: 4))
        XCTAssertEqual(checkboxes.map(\.style.value), [0, 0, 1, 1])
        XCTAssertTrue(try XCTUnwrap(row("AU", in: atLimit.root)).style.disabled)
        XCTAssertTrue(try XCTUnwrap(row("BR", in: atLimit.root)).style.disabled)
        XCTAssertFalse(try XCTUnwrap(row("CA", in: atLimit.root)).style.disabled)
        XCTAssertFalse(try XCTUnwrap(row("JP", in: atLimit.root)).style.disabled)

        let belowLimitCalls = Calls()
        let belowLimit = try screen(belowLimitCalls, selected: [ca.selection, jp.selection], limit: 3)
        try XCTUnwrap(belowLimitCalls.countries)(.list(all))
        _ = belowLimit.flush()
        for id in ["AU", "BR", "CA", "JP"] {
            XCTAssertFalse(try XCTUnwrap(row(id, in: belowLimit.root)).style.disabled)
        }
    }
}
