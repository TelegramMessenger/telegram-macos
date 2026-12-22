import CurrencyFormat
import Foundation
import TelegramCore

public let XTR: String = "XTR"
public let TON: String = "TON"
public let XTR_ICON = "Icon_Peer_Premium"
public let TINY_SPACE = "\u{2009}\u{2009}"

public extension String {
    var prettyCurrencyNumber: String { trimmedCurrencyNumber(fractionDigits: 4) }
    var prettyCurrencyNumberUsd: String { trimmedCurrencyNumber(fractionDigits: 2) }

    private func trimmedCurrencyNumber(fractionDigits: Int) -> String {
        guard let point = utf8.firstIndex(of: UInt8(ascii: ".")),
              let separator = String.Index(point, within: self) else {
            return self
        }
        var end = separator
        var current = index(after: separator)
        for _ in 0 ..< fractionDigits {
            guard current != endIndex else { break }
            let digit = self[current]
            formIndex(after: &current)
            if digit != "0" && digit != "." {
                end = current
            }
        }
        return end == endIndex ? self : String(self[..<end])
    }
}

public func suggestedPostTonShare(_ nanotons: Int64, share: Double) -> String {
    let shared = Int64((Double(nanotons) * share).rounded())
    let fraction = String(shared % 1_000_000_000)
    return "\(shared / 1_000_000_000).\(String(repeating: "0", count: 9 - fraction.count))\(fraction)".prettyCurrencyNumberUsd
}

public extension StarsAmount {
    func string(_ currency: CurrencyAmount.Currency, abs _abs: Bool = false) -> String {
        switch currency {
        case .stars: return stringValue
        case .ton: return formatCurrencyAmount(_abs ? abs(value) : value, currency: "TON").prettyCurrencyNumberUsd
        }
    }
}

public extension CurrencyAmount.Currency {
    var stringValue: String {
        switch self {
        case .stars: return "XTR"
        case .ton: return "TON"
        }
    }

    init(_ stringValue: String) {
        self = stringValue == "TON" ? .ton : .stars
    }
}

public extension CurrencyAmount {
    var fullyFormatted: String {
        switch currency {
        case .ton:
            return amount.string(currency) + " TON"
        case .stars:
            return L.star.listItemCount(Int(amount.value)).replacingOccurrences(of: "\(amount.value)", with: amount.value.separatedNumber)
        }
    }
}
