import TelegramCore

public enum LoomPasswordCheckError: Error {
    case wrong, generic, custom(String)
}

extension LoomAppDataAccountBackend {
    public static func bindPaidMedia(_ tx: StarsContext.State.Transaction, _ id: String, _ images: inout [String: ImageMediaReference], _ files: inout [String: FileMediaReference]) -> Bool {
        guard let media = tx.media.first, let message = tx.paidMessageId else { return false }
        let ref = StarsTransactionReference(peerId: message.peerId, ton: tx.count.currency == .ton, id: tx.id, isRefund: tx.flags.contains(.isRefund))
        if let image = media as? TelegramMediaImage { images[id] = .starsTransaction(transaction: ref, media: image) }
        else if let file = media as? TelegramMediaFile { files[id] = .starsTransaction(transaction: ref, media: file) }
        else { return false }
        return true
    }

    public static func monetizationSource(_ peer: StarsContext.State.Transaction.Peer, unsupported: String = "unknown") -> (String, EnginePeer?) {
        switch peer {
        case let .peer(value): ("peer", value) case .appStore: ("appStore", nil) case .fragment: ("fragment", nil)
        case .playMarket: ("playMarket", nil) case .premiumBot: ("premiumBot", nil) case .unsupported: (unsupported, nil)
        case .ads: ("ads", nil) case .apiLimitExtension: ("apiLimitExtension", nil)
        }
    }

    public static func monetizationGift(_ native: StarsContext.State.Transaction) -> TelegramMediaFile? {
        guard !native.flags.contains(.isStarGiftAuctionBid), let gift = native.starGift else { return nil }
        switch gift {
        case let .generic(value): return value.file
        case let .unique(value): return value.modelFile
        }
    }
}
