import LoomCore
@testable import GiftTransferHeaderFixture

private func headerExamples(slot: String) -> [ScreenExample] {
    func example(_ name: String, _ mode: TransferUniqueGiftHeaderItem.TransferType, own: Bool = false,
                 peer: Bool = true, restricted: Bool = false, ton: Bool = false) -> ScreenExample {
        ScreenExample(name: name, identifiesUnnamedTapsByPath: true, makeInitialState: {
            StarsHooks.shared.restrictGiftResaleToStars = restricted
            let inputs = GiftTransferHeaderLoomLibrary.Inputs(gift: .init(title: "Rose", number: 234, file: 2),
                toPeer: peer ? .init(id: own ? 1 : 2, displayTitle: "Alice") : nil, context: TransferAccount(),
                transferType: mode, buyForSelected: ton ? .ton : .stars, hasClose: true)
            return [slot: GiftTransferHeaderLoomLibrary.record(inputs, images: .init())]
        })
    }
    return [example("transfer", .transfer), example("withdraw", .transfer, own: true), example("sell", .sell),
            example("reset-theme", .resetTheme), example("onchain", .onchainConfirmation("External title"), peer: false),
            example("buy-stars", .buy(onlyTon: false)), example("buy-ton", .buy(onlyTon: false), ton: true),
            example("only-ton", .buy(onlyTon: true)), example("restricted", .buy(onlyTon: true), restricted: true)]
}

func transferHeaderExamples() -> [ScreenExample] { headerExamples(slot: "header") }
func reviewHeaderExamples() -> [ScreenExample] { headerExamples(slot: "giftHeader") }
