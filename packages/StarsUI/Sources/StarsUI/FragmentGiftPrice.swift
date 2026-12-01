import Cocoa
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import GeneralRows
import Localization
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

private func fragmentGiftPriceInput(_ nanotons: Int64) -> String {
    let whole = nanotons / 1_000_000_000
    let fraction = nanotons % 1_000_000_000
    guard fraction != 0 else { return String(whole) }
    let digits = String(format: "%09lld", fraction)
    let trimmed = String(digits.reversed().drop(while: { $0 == "0" }).reversed())
    return "\(whole).\(trimmed)"
}

struct FragmentGiftPriceLimits {
    static let defaultMinimum: Int64 = 10_000_000
    static let defaultMaximum: Int64 = 1_000_000_000_000_000

    let minimum: Int64
    let maximum: Int64

    init(minimum: Double, maximum: Double) {
        let minimum = Int64(exactly: minimum).flatMap { $0 > 0 ? $0 : nil } ?? Self.defaultMinimum
        let maximum = Int64(exactly: maximum).flatMap { $0 > 0 ? $0 : nil } ?? Self.defaultMaximum
        self.minimum = minimum <= maximum ? minimum : Self.defaultMinimum
        self.maximum = minimum <= maximum ? maximum : Self.defaultMaximum
    }

    static func allowsReplacementText(_ text: String) -> Bool {
        return text.utf8.allSatisfy { (48...57).contains($0) || $0 == 46 || $0 == 44 }
    }

    func correctedInput(_ text: String) -> (text: String, clamped: Bool)? {
        guard Self.allowsReplacementText(text) else { return nil }
        guard !text.isEmpty else { return ("", false) }

        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let integer = parts.first else { return nil }
        let digits = integer.drop(while: { $0 == "0" })
        let whole = digits.isEmpty ? "0" : String(digits)
        let value = parts.count == 2 ? whole + "." + String(parts[1].prefix(2)) : whole
        if let amount = fragmentGiftPriceNanotons(value) {
            if amount > self.maximum {
                return (fragmentGiftPriceInput(self.maximum), true)
            }
        } else if whole != "0" {
            return (fragmentGiftPriceInput(self.maximum), true)
        }
        return (value, false)
    }

    func validAmount(_ text: String) -> Int64? {
        guard let amount = fragmentGiftPriceNanotons(text), (self.minimum...self.maximum).contains(amount) else {
            return nil
        }
        return amount
    }
}

func showFragmentGiftPrice(context: any AccountContextProtocol, window: Window, initialAmount: Int64?, title: String? = nil, isChangingPrice: Bool = false, completed: @escaping (Int64) -> Void) {
    let limits = FragmentGiftPriceLimits(
        minimum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_min", orElse: Double(FragmentGiftPriceLimits.defaultMinimum)),
        maximum: context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_max", orElse: Double(FragmentGiftPriceLimits.defaultMaximum))
    )
    let title = title ?? strings().fragmentGiftPriceListOnFragment
    let priceLabel = strings().fragmentGiftPricePriceInTON
    let range = strings().fragmentGiftPriceAllowedPrice(fragmentGiftDisplayPrice(limits.minimum), fragmentGiftDisplayPrice(limits.maximum))
    let icon = NSImage(named: "Wallet_TransactionGram")?.precomposed()
    let identifier = InputDataIdentifier("fragment_listing_price")
    let initial = initialAmount.map(fragmentGiftPriceInput) ?? ""
    var lastAcceptedInput = initial
    let rowData = InputDataRowData(
        viewType: .singleItem,
        allowsReplacementText: FragmentGiftPriceLimits.allowsReplacementText,
        shouldShakeOnFilterCorrection: { limits.correctedInput($0)?.clamped == true }
    )
    let entries: [InputDataEntry] = [
        .sectionId(0, type: .customModern(10)),
        .input(sectionId: 1, index: 0, value: .string(initial), error: nil, identifier: identifier, mode: .plain, data: rowData, placeholder: .init(icon: icon, centersIconVertically: true), inputPlaceholder: priceLabel, filter: { text in
            if text != lastAcceptedInput, let corrected = limits.correctedInput(text) {
                lastAcceptedInput = corrected.text
            }
            return lastAcceptedInput
        }, limit: 30),
        .desc(sectionId: 1, index: 1, text: .plain(range), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)),
        .sectionId(1, type: .customModern(10)),
    ]
    let controller = InputDataController(dataSignal: .single(InputDataSignalValue(entries: entries)), title: title)
    controller.autoInputAction = true
    let acceptTitle = isChangingPrice ? strings().fragmentGiftPriceSavePrice : strings().starNftSellButtonSell
    let interactions = ModalInteractions(acceptTitle: acceptTitle, accept: { [weak controller] in
        controller?.validateInputValues()
    }, singleButton: true)
    controller.didAppear = { [weak controller] _ in
        controller?.updateInputValues()
    }
    controller.updateDatas = { [weak interactions] data in
        let text = data[identifier]?.stringValue ?? ""
        interactions?.updateEnables(limits.validAmount(text) != nil)
        return .none
    }
    let modal = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(340, 200))
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in modal?.close() })
    controller.validateData = { [weak modal] data in
        guard let amount = data[identifier]?.stringValue.flatMap(limits.validAmount) else {
            return .fail(.fields([identifier: .shake]))
        }
        modal?.close()
        completed(amount)
        return .none
    }
    showModal(with: modal, for: window)
}
