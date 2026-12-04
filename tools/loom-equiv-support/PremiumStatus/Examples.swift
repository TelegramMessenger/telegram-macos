import LoomCore
@testable import PremiumStatusFixture

func premiumStatusExamples() -> [ScreenExample] {
    let items = [
        StatusItemFixture(file: ("Custom", "Sticker"), clear: true),
        StatusItemFixture(file: ("Custom", "Sticker"), clear: false),
        StatusItemFixture(file: (nil, "Sticker"), clear: false),
        StatusItemFixture(file: (nil, nil), clear: false),
        StatusItemFixture(file: ("", "Sticker"), clear: false),
        StatusItemFixture(file: (nil, ""), clear: false),
    ].enumerated().map { $0.element.value(id: String($0.offset)) }
    let section: Value = ["id": "recent", "title": "", "items": .list(items)]
    return ["status", "reaction"].flatMap { mode in
        ["", "search"].map { query in
            ScreenExample(name: "\(mode) \(query.isEmpty ? "catalog" : "search")",
                          state: ["mode": .string(mode), "query": .string(query)],
                          functions: ["motion.reduced": true,
                                      "premiumStatus.catalog": ["ready": true, "sections": .list([section])],
                                      "premiumStatus.search": ["loading": false, "items": .list(items)]])
        }
    }
}
