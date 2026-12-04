import LoomCore
import LoomTelegram
@testable import GiftSaleFixture

func giftSaleExamples() -> [ScreenExample] {
    [("stars", ""), ("stars", "125"), ("ton", ".25"), ("ton", "0")].map { currency, amount in
        ScreenExample(name: currency + "-" + amount, state: ["currency": .string(currency), "amountText": .string(amount)],
                      functions: ["starGiftSell.floorPrice": 10, "starGiftSell.convert": "", "text.digits": "", "starGiftSell.filterTonInput": ""],
                      identifiesUnnamedTapsByPath: true, makeLibrary: { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implement("starGiftSell.quote") { Sale.quote($0[0].text, currencyName: $0[1].text, context: SaleContext()) }
            return libraries
        })
    }
}
