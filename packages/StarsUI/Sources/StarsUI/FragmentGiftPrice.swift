import Cocoa
import InputDataUI
import TGUIKit
import TelegramContext
import CurrencyFormat

public func fragmentGiftDisplayPrice(_ nanotons: Int64) -> String {
    return formatTonAmountText(nanotons, maxDecimalPositions: nil) + " TON"
}

func fragmentGiftShortPrice(_ nanotons: Int64) -> String {
    return formatTonAmountText(nanotons, maxDecimalPositions: 2) + " TON"
}

func fragmentGiftPriceNanotons(_ text: String) -> Int64? {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard let whole = parts.first, !whole.isEmpty, parts.count <= 2,
          parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
          let integer = Int64(whole) else { return nil }
    let fraction = parts.count == 2 ? parts[1] : ""
    guard fraction.count <= 9 else { return nil }
    let fractional = Int64(fraction + String(repeating: "0", count: 9 - fraction.count)) ?? 0
    let (scaled, scaleOverflow) = integer.multipliedReportingOverflow(by: 1_000_000_000)
    let (amount, amountOverflow) = scaled.addingReportingOverflow(fractional)
    return !scaleOverflow && !amountOverflow && amount > 0 ? amount : nil
}

func fragmentGiftPriceInput(_ nanotons: Int64) -> String {
    let whole = nanotons / 1_000_000_000
    let fraction = nanotons % 1_000_000_000
    guard fraction != 0 else { return String(whole) }
    let digits = String(format: "%09lld", fraction)
    let trimmed = String(digits.reversed().drop(while: { $0 == "0" }).reversed())
    return "\(whole).\(trimmed)"
}

func fragmentGiftPriceAllowsReplacementText(_ text: String) -> Bool {
    return text.utf8.allSatisfy { (48...57).contains($0) || $0 == 46 || $0 == 44 }
}

func showFragmentGiftPrice(context: any AccountContextProtocol, window: Window, initialAmount: Int64?, title: String? = nil, isChangingPrice: Bool = false, completed: @escaping (Int64) -> Void) {
    let token = UUID().uuidString
    if let controller = LoomScreens.controller(
        "stars.fragment_price",
        context: context,
        state: FragmentGiftPriceLoomLibrary.state(title: title, isChangingPrice: isChangingPrice),
        native: ["token": token, "initialAmount": initialAmount as Any],
        onResult: { value in
            if let amount = FragmentGiftPriceLoomLibrary.result(value, token: token) {
                completed(amount)
            }
        }
    ) as? ModalViewController {
        showModal(with: controller, for: window)
    }
}
