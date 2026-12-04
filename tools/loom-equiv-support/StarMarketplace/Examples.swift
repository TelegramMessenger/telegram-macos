import LoomCore
import LoomTelegram
@testable import StarMarketplaceFixture

func starMarketplaceExamples() -> [ScreenExample] {
    func example(_ name: String, grams: Value, craft: Bool) -> ScreenExample {
        ScreenExample(name: name, state: ["craft": .bool(craft)], functions: ["time.now": 1000], identifiesUnnamedTapsByPath: true) { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("marketplace.state") { _, _, update in
                var data: [String: Value] = [
                    "ready": true, "title": "Desk Calendar", "count": 5, "hasListingState": true,
                    "loading": false, "canLoadMore": false, "sorting": "date", "showSortSelection": true,
                    "attributes": [], "selected": [], "currencies": [], "selectedCurrencies": [],
                    "initialCurrencies": [], "owned": [], "listings": [], "timeOffset": 0,
                ]
                data.merge(marketplaceBalance(starsText: "12,345", gramsValue: grams)) { _, value in value }
                update(.record(data))
                return {}
            }
            libraries.implement("marketplace.textWidth") { args in .int(args[0].text.count * 7) }
            return libraries
        }
    }
    return [
        example("stars", grams: .null, craft: false),
        example("stars-and-grams", grams: "25.50", craft: false),
        example("craft", grams: .null, craft: true),
    ]
}
