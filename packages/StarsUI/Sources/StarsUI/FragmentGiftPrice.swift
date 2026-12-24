import PlatformServices
import LoomCore
import InputDataUI
import TelegramContext
import CurrencyFormat

func fragmentGiftDisplayPrice(_ nanotons: Int64) -> String {
    return formatTonAmountText(nanotons, maxDecimalPositions: nil) + " TON"
}

func showFragmentGiftPrice(context: any AccountContextProtocol, window: PlatformWindow, initialAmount: Int64?, title: String? = nil, isChangingPrice: Bool = false, completed: @escaping (Int64) -> Void) {
    var state: [String: Value] = ["changing": .bool(isChangingPrice), "initialAmount": initialAmount.map { .int(Int($0)) } ?? .null]
    if let title { state["titleKey"] = .string(title) }
    LoomScreens.present("stars.fragment_price", context: context, state: state, window: window, onResult: { value in
        if let amount = value.asInt, amount > 0 { completed(Int64(amount)) }
    })
}
