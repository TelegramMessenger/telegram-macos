import LoomCore
@testable import AuctionBidFixture

func auctionBidExamples() -> [ScreenExample] {
    func example(_ name: String, amount: Int, custom: Bool = false) -> ScreenExample {
        let minimum = amount + 1
        let peer: Value = ["id": "bidder", "name": "Alice", "avatar": "peer:1", "place": 1, "rankWidth": 24,
                           "outbid": false, "amount": .int(amount)]
        let data: Value = ["ready": true, "balance": 20000, "minimum": .int(amount), "myMinimum": .int(minimum),
                           "myBid": 0, "maximum": 50000, "round": 1, "bidDate": 1, "acquired": 0, "dropSize": 3,
                           "nextDrop": 200, "giftsLeft": 20, "top": .list([peer])]
        let fields: [String: Value] = ["custom": .bool(custom), "customText": "1", "customMaximum": 20000, "customDropSize": 3]
        return ScreenExample(name: name, state: fields, functions: [
            "auctionBid.state": data, "time.now": 100, "auctionBid.color": "accent", "auctionBid.badgeLayout": .null,
            "auctionBid.countdown": "1:40", "format.number": .string(String(amount)), "text.number": 1,
        ], events: ["primary": [], "updateButton": []], identifiesUnnamedTapsByPath: true,
           presentationFunctions: ["auctionBid.starsLabel", "auctionBid.groupedAmount"], observedSlots: ["button", "error"]) { _ in
            auctionBidLabels()
        }
    }
    return [example("one", amount: 1), example("grouped", amount: 12345), example("custom-shortfall", amount: 5000, custom: true)]
}
