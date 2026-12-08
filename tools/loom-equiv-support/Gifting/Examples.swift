import LoomCore
@testable import GiftingFixture

func giftingExamples() -> [ScreenExample] {
    func example(_ name: String, peer: String, selfGift: Bool = false) -> ScreenExample {
        ScreenExample(name: name, state: ["selfGift": .bool(selfGift)], functions: ["account.isPremium": false],
                      identifiesUnnamedTapsByPath: true, presentationFunctions: ["gifting.intro"], makeLibrary: { _ in
            Catalog.fixture(peer)
        })
    }
    return [example("recipient", peer: "Alice"), example("markdown-name", peer: "[**Bob**](stars) 😃"),
            example("empty-name", peer: ""), example("self", peer: "Alice", selfGift: true)]
}
