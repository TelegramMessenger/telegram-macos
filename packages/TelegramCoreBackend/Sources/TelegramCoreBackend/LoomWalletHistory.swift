import LoomCore
import Postbox
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    static func walletOperation(_ tx: WalletContext.Transaction?) -> Value {
        guard let tx, let action = tx.onchainGiftAction else { return .null }
        let kind: String
        switch action {
        case .buy: kind = action.isSoldLot(direction: tx.direction) ? "sold" : "purchased"
        case .list: kind = "listed"
        case let .changePrice(old, new): return ["kind": "price", "old": .optionalInt(old), "new": .integer(new)]
        case .delist: kind = "delisted"
        case .offerCreate: kind = "offerSent"
        case .offerAccept: kind = "offerAccepted"
        case .offerCancel: kind = "offerCancelled"
        case .offerDecline: kind = "offerDeclined"
        case .offerExpire: kind = "offerExpired"
        }
        return ["kind": .string(kind)]
    }

    static func walletOffer(_ tx: WalletContext.Transaction?) -> Value {
        guard let action = tx?.onchainGiftAction, let offer = action.offer else { return .null }
        var fields: LoomRecord = ["address": .string(offer.offerAddress), "counterparty": .optionalString(offer.counterpartyAddress)]
        switch action {
        case let .offerCreate(_, price, funded, fee, expires):
            fields["price"] = .optionalInt(price)
            fields["funded"] = .optionalInt(funded)
            fields["serviceFee"] = .optionalInt(fee)
            fields["expiresAt"] = .optionalInt(expires)
        case let .offerAccept(_, buyer, price, fee):
            fields["isBuyer"] = .bool(buyer)
            fields["price"] = .optionalInt(price)
            fields["serviceFee"] = .optionalInt(fee)
        case let .offerCancel(_, price, refund, fine):
            fields["price"] = .optionalInt(price)
            fields["refund"] = .optionalInt(refund)
            fields["fine"] = .optionalInt(fine)
        case let .offerDecline(_, price, refund), let .offerExpire(_, price, refund):
            fields["price"] = .optionalInt(price)
            fields["refund"] = .optionalInt(refund)
        default: return .null
        }
        return .record(fields)
    }

    static func walletParty(_ peer: WalletContext.Transaction.Peer, title: (EnginePeer) -> String, avatar: (PeerId) -> String) -> LoomRecord {
        var fields: LoomRecord = ["address": .optionalString(peer.address)]
        if let contact = peer.peer {
            fields["name"] = .string(title(contact))
            fields["peerId"] = .peerKey(contact.id)
            fields["avatar"] = .string(avatar(contact.id))
        }
        switch peer {
        case .user: fields["kind"] = "user"
        case .channel: fields["kind"] = "channel"
        case let .address(address, _):
            fields["kind"] = "address"
            fields["address"] = .string(address)
            fields["domain"] = .optionalString(peer.domain)
        case let .onramp(address, _, provider):
            fields["kind"] = "onramp"
            fields["address"] = .string(address)
            fields["provider"] = .string(provider)
        case let .telegramGift(own):
            fields["kind"] = "telegramGift"
            fields["ownProfile"] = .bool(own)
        case .unsupported: fields["kind"] = "unsupported"
        }
        return fields
    }

    static func walletStatus(_ tx: WalletContext.Transaction?) -> Value {
        tx?.status == .pending ? "pending" : tx?.status == .failed ? "failed" : "completed"
    }

    static func walletDirection(_ tx: WalletContext.Transaction?) -> Value {
        tx?.direction == .incoming ? "incoming" : tx?.direction == .unknown ? "unknown" : "outgoing"
    }

    static func walletHistoryItem(_ tx: WalletContext.Transaction, address: String, host: any LoomWalletDashboard, avatar: (PeerId) -> String) -> Value {
        var peer = walletParty(tx.peer, title: host.title, avatar: avatar)
        if case let .address(value, _) = tx.peer {
            peer["address"] = .string(WalletContext.transferAddress(from: value, preserveBounce: true) ?? value)
        }
        let item = tx.collectible, gift = tx.onchainGiftAction
        return ["tx": .string(tx.presentationId), "history": .bool(tx.isVisibleInWalletHistory),
                "kind": tx.kind == .transfer ? "transfer" : tx.kind == .keyChange ? "keyChange" : "deployContract",
                "peer": .record(peer), "collectible": item.map { ["address": .string($0.address), "name": .string($0.name), "kind": .integer($0.kind.rawValue)] } ?? .null,
                "direction": walletDirection(tx), "status": walletStatus(tx), "selfTransfer": .bool(tx.isSelfTransfer(walletAddress: address)),
                "operation": walletOperation(tx), "hasOffer": .bool(gift?.offer != nil), "giftMovedIn": .bool(gift?.movedCollectibleDirection == .incoming),
                "stakingAction": .optionalInt(tx.stakingAction?.rawValue), "rawAmount": .integer(tx.amount), "fee": .integer(tx.fee),
                "usdt": .bool(tx.currency == .usdt), "timestamp": .integer(tx.timestamp)]
    }
}
