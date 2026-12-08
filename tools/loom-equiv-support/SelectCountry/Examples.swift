import LoomCore
import LoomTelegram
@testable import SelectCountryFixture

func selectCountryExamples() -> [ScreenExample] {
    func country(_ id: String, _ name: String, localizedName: String? = nil, hidden: Bool = false,
                 codes: [Country.CountryCode] = []) -> Country {
        Country(id: id, name: name, localizedName: localizedName, countryCodes: codes, hidden: hidden)
    }

    let canada = country("CA", "Canada", localizedName: "Le Canada", codes: [
        .init(code: "1", prefixes: ["204", "226"], patterns: ["XXX XXX XXXX"]),
        .init(code: "99", prefixes: [], patterns: []),
    ])
    let japan = country("JP", "Japan", localizedName: "日本")
    let hidden = country("AQ", "Antarctica", hidden: true)
    let hiddenUnknown = country("\u{10FFFD}X", "Unknown", hidden: true)
    let visibleInOrder = [
        japan, hidden, country("EG", "مصر"), canada, country("FT", "Fragment"),
        country("TG", "Satellite"), country("XG", "Satellite"), country("XV", "World"),
        country("YL", "World"), country("?", "Unknown"), country("xx", "Unrecognized code"),
        country("NZ", "A country name that is much longer than the picker can show on one line"),
        country("NO", ""), country("BR", "Brazil", localizedName: ""),
    ]
    let oldCanada: Value = .record(["id": "CA", "name": "Previous name", "countryCodes": .list([])])
    let idOnlyJapan: Value = .record(["id": "JP"])
    let missingSelection: Value = .record(["id": "ZZZ"])

    func example(_ name: String, _ countries: [Country], selected: [Value] = [], limit: Int = 10) -> ScreenExample {
        ScreenExample(name: name, state: ["selected": .list(selected), "limit": .int(limit)],
                      events: ["primary": [], "open": [.string(hidden.id)]], observedSlots: ["selected"],
                      makeLibrary: { _ in
                          let libraries = LoomLibraries([LoomTelegramLibraries.countryPicker])
                          libraries.implementSource("countryPicker.countries") { _, _, update in
                              update(SelectCountryLoomLibrary.fixtureRecords(countries))
                              return {}
                          }
                          return libraries
                      })
    }

    return [
        example("empty", []),
        example("hidden-only-with-retained-selection", [hidden, hiddenUnknown], selected: [missingSelection]),
        example("single-visible", [hidden, canada]),
        example("many-in-source-order", visibleInOrder, selected: [idOnlyJapan, oldCanada]),
        example("at-limit", visibleInOrder, selected: [oldCanada, idOnlyJapan], limit: 2),
        example("over-limit", [canada, hidden, japan], selected: [missingSelection, oldCanada], limit: 1),
        example("zero-limit", [hidden, canada], limit: 0),
    ]
}
