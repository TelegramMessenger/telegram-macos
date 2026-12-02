import Foundation
import Localization

func walletRecipientQueryLooksLikeAddress(_ query: String) -> Bool {
    if query.lowercased().hasPrefix("ton://") {
        return true
    }
    if let separator = query.firstIndex(of: ":"), Int(query[..<separator]) != nil {
        return true
    }
    guard !query.hasPrefix("@"), !query.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) else {
        return false
    }
    return query.count == 48 || (query.count > 32 && ["EQ", "UQ", "kQ", "0Q", "Ef", "Uf", "kf", "0f"].contains(where: query.hasPrefix))
}

func walletRecipientNoResultsText(query: String) -> String {
    return walletRecipientQueryLooksLikeAddress(query)
        ? L.wallet.recipientNoResultsItemInvalidAddress
        : L.wallet.recipientNoResultsItemNoResultsFor(query)
}
