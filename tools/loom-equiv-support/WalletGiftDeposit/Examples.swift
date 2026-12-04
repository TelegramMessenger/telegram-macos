import LoomCore
import WalletGiftDepositFixture

func walletGiftDepositExamples() -> [ScreenExample] {
    let fees: [Int64?] = [nil, 0, 1, 1_000_000_000, 1_234_567_890, 12_345_678_901_234]
    return fees.enumerated().map { index, fee in
        ScreenExample(name: "fee-\(index)", state: ["profileName": "Alex", "phone": index == 0 ? "" : "+123"],
                      events: ["primary": []]) { _ in giftDepositFixture(fee) }
    }
}
