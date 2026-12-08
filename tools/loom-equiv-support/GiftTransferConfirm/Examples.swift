import LoomCore
@testable import GiftTransferConfirmFixture

private func transferExamples(slot: String) -> [ScreenExample] {
    func example(_ name: String, withdraw: Bool, paid: Bool, attributes: Bool) -> ScreenExample {
        ScreenExample(name: name, identifiesUnnamedTapsByPath: true, makeInitialState: {
            var gift = StarGift.UniqueGift(title: "Desk Calendar", number: 234)
            if attributes {
                let rare = StarGift.UniqueGift.Attribute.Rarity(badgeText: "0.5%")
                gift.file = 1
                gift.attributes = [.model("June", 0, rare, 0), .pattern("Sun", 0, rare), .other,
                                   .backdrop("Night", 0, 0, 0, 0, 0, rare)]
                gift.valueAmount = 12
                gift.valueCurrency = "EUR"
            }
            let peer = EnginePeer(id: withdraw ? 1 : 2, displayTitle: "Alice")
            let header = GiftTransferConfirmLoomLibrary.header(context: TransferAccount(), gift: gift, peer: peer, images: .init())
            let record = GiftTransferConfirmLoomLibrary.record(gift: gift, peer: peer, transferStars: paid ? 1200 : nil, header: header)
            var state = slot == "transfer" ? giftingCancelState() : [:]
            state[slot] = record
            return state
        })
    }
    return [example("withdraw-free", withdraw: true, paid: false, attributes: false),
            example("transfer-paid", withdraw: false, paid: true, attributes: true)]
}

func transferConfirmExamples() -> [ScreenExample] { transferExamples(slot: "gift") }
func giftingConfirmExamples() -> [ScreenExample] { transferExamples(slot: "transfer") }
