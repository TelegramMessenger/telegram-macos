import LoomCore
import LoomTelegram
@testable import GiftModelBuilderFixture

func giftmodelbuilderExamples() -> [ScreenExample] {
    typealias Attribute = GiftBuilderInput.Attribute
    let model = Attribute.model("", 1, .permille(0), false)
    let rare = Attribute.model(FixtureDomain.strings[3], 2, .rare, true)
    let sameName = Attribute.model("", 3, .permille(-1), false)
    let backdrop = Attribute.backdrop("Blue", 4, 0x345678, 0, 0, 0, .permille(20))
    let symbol = Attribute.pattern(FixtureDomain.strings[2], 5, .epic)
    let otherBackdrop = Attribute.backdrop("", 6, 0x123456, 0, 0, 0, .uncommon)
    let otherSymbol = Attribute.pattern("", 7, .legendary)
    let mixed: [Attribute] = [model, .originalInfo, symbol, backdrop, rare, otherBackdrop, sameName, otherSymbol]
    let catalog = (0..<600).map { index in
        Attribute.model("Model \(index)", index, .permille(15), index % 4 == 3)
    }
    func example(_ name: String, _ attributes: [Attribute], loading: Bool = false, configure: @escaping (GiftBuilderInput) -> Void = { _ in }) -> ScreenExample {
        ScreenExample(name: name, functions: ["motion.reduced": false, "time.tick": 0],
                      events: loading ? [:] : ["toggleModelFilter": [], "selectSection": [9], "selectAttribute": [0, 50]],
                      observedSlots: ["section", "mode", "modelFilter", "selectedModel", "selectedBackdrop", "selectedSymbol", "rng"]) { _ in
            let input = GiftBuilderInput()
            configure(input)
            input.preloadedAttributes = attributes
            input.isLoadingOverride = loading
            let libraries = LoomLibraries([LoomTelegramLibraries.giftModelBuilder])
            libraries.implementSource("giftModelBuilder.state") { _, _, update in
                input.start(update: update)
            }
            return libraries
        }
    }
    return [
        example("loading", [], loading: true),
        example("empty", []),
        example("single-crafted", [rare]) { $0.onlyCraftedModels = true },
        example("mixed", mixed),
        example("large-catalog-tabs", catalog) {
            $0.defaultMode = .backdrops
            $0.initialModeOverride = "custom"
            $0.selectedModelOverride = catalog[0]
        },
        example("percent-boundaries", [
            .model("Minimum", 10, .permille(.min), false), .model("Maximum", 11, .permille(.max), false),
            .model("Tenth", 12, .permille(1), false), .model("Whole", 13, .permille(10), false),
        ]),
        example("unique-backdrops", mixed) {
            $0.gift = .unique(.init(attributes: [model, rare, otherBackdrop, otherSymbol, .originalInfo]))
            $0.defaultMode = .backdrops
        },
        example("unique-symbols", mixed) {
            $0.gift = .unique(.init(attributes: [sameName, symbol]))
            $0.defaultMode = .symbols
        },
        example("partial-override", mixed) {
            $0.gift = .unique(.init(attributes: [rare]))
            $0.selectedModelOverride = sameName
            $0.selectedSymbolOverride = .pattern("Missing", 8, .epic)
            $0.initialModeOverride = "unknown"
        },
    ]
}
