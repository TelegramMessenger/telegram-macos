import LoomCore
@testable import AuctionPreviewFixture

func auctionPreviewExamples() -> [ScreenExample] {
    func example(_ name: String, _ gift: StarGift.Gift?, _ state: GiftAuctionContext.State.AuctionState?,
                 acquired: Int32 = 0, now: Int = 120) -> ScreenExample {
        ScreenExample(name: name, functions: ["time.now": .int(now), "format.number": "1,000",
            "StarAuctionPreview.tableLayout": ["left": 100, "heights": [40, 40, 40, 40, 40, 40, 40], "hairline": 1]],
            events: ["link": ["about"], "primary": []], presentationFunctions: ["StarAuctionPreview.spans"],
            observedSlots: ["button"]) { _ in
            let auction = state.map { Star_AuctionPreviewLoomLibrary.Auction(gift: .init(generic: gift), state: $0, acquiredCount: acquired) }
            return Star_AuctionPreviewLoomLibrary.fixture(gift: gift, auction: auction)
        }
    }
    let ongoing = GiftAuctionContext.State.AuctionState.ongoing(1, 100, 300, 1, [], [], 150, 20, 2, 5,
        [.generic(1, 10), .generic(2, 20), .extendable(4, 30, 2, 5)], 0)
    let gift = StarGift.Gift(title: "Rose **No. 1**", upgradeVariantsCount: 1250)
    return [example("absent", nil, nil), example("no-state-or-title", .init(), nil),
            example("upcoming-schedule", gift, ongoing, now: 50), example("active-variants", gift, ongoing),
            example("active-acquired", gift, ongoing, acquired: 1), example("finished", gift, .finished(100, 200, 1000, nil, nil, nil), acquired: 21)]
}
