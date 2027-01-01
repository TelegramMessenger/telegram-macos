import Foundation
import InputDataUI
import LoomApp
import TelegramContext
import TelegramCore
import TelegramUtils

public enum ChatServicePresentation {
    private static let document = LoomDocumentEvaluator(id: "chat.service.presentation", document: try? LoomScreenSource.bundled(id: "chat.service.presentation", bundle: .module).bundledDocument(),
                                                        environment: { LoomStrings.shared }, libraries: .standard, trust: .app)

    public static func resolve(_ handler: String, _ facts: [String: Value] = [:]) -> Value? {
        document.value(handler, facts.isEmpty ? [] : [.record(facts)], slot: "output")
    }

    public static func text(_ handler: String, _ facts: [String: Value] = [:]) -> String? {
        plain(resolve(handler, facts))
    }

    public static func plain(_ text: Value?) -> String? {
        guard let runs = text?.asList else { return text?.asString }
        return runs.map { run in
            guard case let .record(run) = run else { return "" }
            return run["text"]?.asString ?? ""
        }.joined()
    }

    public static func record(_ handler: String, _ facts: [String: Value]) -> LoomRecord? {
        guard case let .record(record)? = resolve(handler, facts) else { return nil }
        return record
    }

    public static func peers(_ ids: [EnginePeer.Id], in message: EngineRawMessage) -> Value {
        .list(ids.enumerated().map { index, id in
            .record(["index": .int(index), "id": .string("\(id.toInt64())"), "available": .bool(message.peers[id] != nil)])
        })
    }

    public static func members(_ action: TelegramMediaActionType, in message: EngineRawMessage, by author: String, byAccount: Bool, plain: Bool = false, names: ([EnginePeer.Id]) -> [String]) -> Value? {
        let common: [String: Value] = ["author": .string(author), "byAccount": .bool(byAccount), "channel": .bool(message.peers[message.id.peerId]?.isChannel == true), "plain": .bool(plain)]
        func say(_ handler: String, _ facts: [String: Value]) -> Value? { resolve(handler, common.merging(facts) { $1 }) }
        func list(_ ids: [EnginePeer.Id]) -> Value { .list(names(ids).map(Value.string)) }
        func change(_ ids: [EnginePeer.Id], adding: Bool) -> Value? {
            say("memberChange", ["adding": .bool(adding), "own": .bool(ids.first == message.author?.id), "names": list(ids)])
        }
        func notice(_ kind: String) -> Value? { say("memberNotice", ["kind": .string(kind)]) }
        switch action {
        case let .addedMembers(ids): return change(ids, adding: true)
        case let .removedMembers(ids): return change(ids, adding: false)
        case .joinedByLink: return notice("joinedByLink")
        case .joinedByRequest: return notice("joinedByRequest")
        case .peerJoined: return notice("joinedTelegram")
        case .joinedChannel: return resolve("joinedChannel")
        case .joinedViaCommunity: return resolve("joinedViaCommunity", common)
        case let .groupCreated(title): return say("groupCreated", ["title": .string(title)])
        case let .groupCreatorChange(change):
            return say("creatorChanged", ["pending": .bool(change.kind == .pending), "names": list([change.targetPeerId])])
        default: return nil
        }
    }

    public static func starGift(_ message: EngineMessage, authorName: String, accountPeerId: EnginePeer.Id, price: Int64, upgradeStars: Int64?, prepaid: Bool, upgradeSeparate: Bool,
                                auctionAcquired: Bool, senderId: EnginePeer.Id?, peerId: EnginePeer.Id?, chat: Bool, recipient: EnginePeer? = nil, plain: Bool = false) -> Value? {
        let sender = senderId.flatMap { message.peers[$0] }
        func name(_ title: String?) -> Value { title.map(Value.string) ?? .null }
        return resolve("starGift", [
            "author": .string(authorName), "byAccount": .bool(message.author?.id == accountPeerId), "own": .bool(message.id.peerId == accountPeerId), "chat": .bool(chat), "plain": .bool(plain),
            "price": .int(Int(price)), "upgradeStars": upgradeStars.map { .int(Int($0)) } ?? .null, "prepaid": .bool(prepaid), "separate": .bool(upgradeSeparate), "auction": .bool(auctionAcquired),
            "sender": name(sender?.compactDisplayTitle), "senderTitle": name(sender?.displayTitle), "senderIsAccount": .bool(senderId == accountPeerId), "senderIsAuthor": .bool(senderId == message.author?.id),
            "recipient": name(recipient?._asPeer().compactDisplayTitle), "channel": name(peerId.flatMap { message.peers[$0] }?.displayTitle)
        ])
    }

    public static func giftOffer(_ action: TelegramMediaActionType, in message: EngineRawMessage, byAccount: Bool, plain: Bool = false) -> Value? {
        var facts: [String: Value] = ["peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? ""), "byAccount": .bool(byAccount), "plain": .bool(plain)]
        let offer: (gift: StarGift, amount: CurrencyAmount)
        switch action {
        case let .starGiftPurchaseOffer(gift, amount, _, _, _): offer = (gift, amount)
        case let .starGiftPurchaseOfferDeclined(gift, amount, hasExpired):
            offer = (gift, amount)
            facts[hasExpired ? "expired" : "declined"] = .bool(true)
        default: return nil
        }
        guard let gift = offer.gift.unique else { return nil }
        return resolve("giftOffer", facts.merging(["gift": .string("\(gift.title) #\(gift.number)"), "price": .string(offer.amount.fullyFormatted)]) { $1 })
    }

    public static func suggestedPost(_ action: TelegramMediaActionType, in message: EngineRawMessage, accountPeerId: EnginePeer.Id, plain: Bool = false) -> Value? {
        let peer = message.peers[message.id.peerId] as? TelegramChannel
        let linked = peer?.linkedMonoforumId.flatMap { message.peers[$0] as? TelegramChannel }
        let canManage = Value.bool(linked?.hasPermission(.manageDirect) == true)
        switch action {
        case let .suggestedPostSuccess(amount):
            return resolve("suggestedPostSuccess", ["channel": .string(peer?.title ?? ""), "amount": .string(amount.fullyFormatted), "plain": .bool(plain)])
        case let .suggestedPostRefund(info):
            return resolve("suggestedPostRefund", ["userInitiated": .bool(info.isUserInitiated), "monoforum": .bool(peer?.isMonoForum == true), "canManageLinked": canManage, "plain": .bool(plain)])
        case let .suggestedPostApprovalStatus(status):
            var facts: [String: Value] = ["peer": .string((linked ?? peer)?.title ?? ""), "canManage": canManage, "incoming": .bool(message.effectivelyIncoming(accountPeerId))]
            switch status {
            case let .approved(timestamp, amount):
                facts["approved"] = .bool(true)
                facts["date"] = timestamp.map { .int(Int($0)) }
                facts["amount"] = amount.flatMap { $0.amount.value > 0 ? .string($0.fullyFormatted) : nil }
                facts["currency"] = amount.map { .string($0.currency == .ton ? "ton" : "stars") }
            case let .rejected(.lowBalance(needed), _):
                facts["lowBalance"] = .bool(true)
                facts["currency"] = .string(needed.currency == .ton ? "ton" : "stars")
            case let .rejected(.generic, comment):
                facts["comment"] = comment.map(Value.string)
            }
            return resolve("suggestedPostStatus", facts)
        default: return nil
        }
    }

    public static func sharing(_ action: TelegramMediaActionType, in message: EngineRawMessage, by author: String, byAccount: Bool, context: (any AccountContextProtocol)?, plain: Bool = false) -> LoomRecord? {
        var facts: [String: Value] = ["author": .string(author), "byAccount": .bool(byAccount), "plain": .bool(plain)]
        if case let .copyProtectionRequest(expired, previous, disabled) = action {
            facts["privateChat"] = .bool(message.id.peerId.namespace == Namespaces.Peer.CloudUser)
            facts["incoming"] = .bool(message.flags.contains(.Incoming))
            facts["previous"] = .bool(previous)
            facts["disabled"] = .bool(disabled)
            facts["expired"] = .bool(expired)
            facts["period"] = .int(Int(context?.appConfiguration.getGeneralValue("no_forwards_request_expire_period", orElse: 86400) ?? 86400))
            facts["timestamp"] = .int(Int(message.timestamp))
            facts["now"] = .int(Int(context?.timestamp ?? Int32(Date().timeIntervalSince1970)))
        } else if case let .copyProtectionToggle(_, disabled) = action {
            facts["disabled"] = .bool(disabled)
        }
        return record("copyProtection", facts)
    }
}
