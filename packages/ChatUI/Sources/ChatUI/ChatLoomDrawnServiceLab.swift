#if DEBUG || LOOM_BENCH
import Cocoa
import LocalAnimations
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum ChatLoomDrawnServiceLab {
    static let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7_770_260))
    static let memberIds = (0 ..< 3).map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_261 + Int64($0))) }
    static let count: Int32 = 40
    static let base: Int32 = 1_700_000_000

    static func timestamp(_ i: Int32) -> Int32 {
        base + (i / 6) * 86_400 + (i % 6) * 600
    }

    static let uniqueGift = StarGift.UniqueGift(
        id: 7_770_299, giftId: 1, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: .name("Service Lab"),
        attributes: [.model(name: "Calendar", file: LocalAnimatedSticker.gift.file, rarity: .permille(5), crafted: false)],
        availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil,
        resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil,
        valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil,
        hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
    )

    static func cardAction(_ i: Int32) -> TelegramMediaAction? {
        switch i {
        case 9: return TelegramMediaAction(action: .giftPremium(currency: "USD", amount: 1399, days: 90, cryptoCurrency: nil, cryptoAmount: nil, text: "Happy birthday from the service lab", entities: nil))
        case 15: return TelegramMediaAction(action: .giftStars(currency: "USD", amount: 499, count: 250, cryptoCurrency: nil, cryptoAmount: nil, transactionId: nil))
        case 21: return TelegramMediaAction(action: .gramTransfer(amount: 1_500_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG", transactionId: "lab-transfer", comment: "Thanks for lunch", commentEncrypted: false))
        case 22: return TelegramMediaAction(action: .gramTransfer(amount: 100_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG", transactionId: "lab-sent-transfer", comment: nil, commentEncrypted: false))
        case 27: return TelegramMediaAction(action: .starGiftUnique(gift: .unique(uniqueGift), isUpgrade: false, isTransferred: false, savedToProfile: false, canExportDate: nil, transferStars: nil, isRefunded: false, isPrepaidUpgrade: false, peerId: nil, senderId: nil, savedId: nil, resaleAmount: nil, canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: false))
        case 33: return TelegramMediaAction(action: .starGiftPurchaseOffer(gift: .unique(uniqueGift), amount: CurrencyAmount(amount: StarsAmount(value: 500, nanos: 0), currency: .stars), expireDate: Int32(Date().timeIntervalSince1970) + 7200, isAccepted: false, isDeclined: false))
        case 34: return TelegramMediaAction(action: .starGiftPurchaseOffer(gift: .unique(uniqueGift), amount: CurrencyAmount(amount: StarsAmount(value: 750, nanos: 0), currency: .stars), expireDate: base, isAccepted: true, isDeclined: false))
        default: return nil
        }
    }

    static func action(_ i: Int32) -> TelegramMediaAction? {
        if let card = cardAction(i) { return card }
        switch i % 8 {
        case 0: return TelegramMediaAction(action: .groupCreated(title: "Service Lab"))
        case 1: return TelegramMediaAction(action: .addedMembers(peerIds: [memberIds[Int(i) % memberIds.count]]))
        case 2: return TelegramMediaAction(action: .titleUpdated(title: i % 3 == 0 ? "Service Lab with a much longer title that wraps onto a second line of the pill" : "Service Lab \(i)"))
        case 3: return TelegramMediaAction(action: .joinedByLink(inviter: memberIds[0]))
        case 4: return TelegramMediaAction(action: .pinnedMessageUpdated)
        case 5: return TelegramMediaAction(action: .historyScreenshot)
        case 6: return TelegramMediaAction(action: .customText(text: "Messages in this chat are drawn by Loom", entities: [], additionalAttributes: nil))
        default: return nil
        }
    }

    static func seed(_ context: any AccountContextProtocol) {
        let selfId = context.peerId
        let semaphore = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction { transaction -> Void in
            populate(transaction, selfId: selfId)
        }.start(completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 5)
    }

    private static func populate(_ transaction: Transaction, selfId: PeerId) {
        if transaction.getPeer(groupId) != nil, transaction.getTopPeerMessageId(peerId: groupId, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        let names = ["Alice", "Bob", "Carol"]
        let members: [Peer] = zip(memberIds, names).map { ChatBubbleLoomBench.user($0.id._internalGetInt64Value(), $1, "Service") }
        transaction.updatePeersInternal(members + [ChatBubbleLoomBench.group(groupId.id._internalGetInt64Value(), title: "Service Lab")], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(groupId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        let messages = (1 ... count).map { i -> StoreMessage in
            let author = i % 4 == 0 || i == 22 ? selfId : memberIds[Int(i) % memberIds.count]
            let media: [Media] = action(i).map { [$0] } ?? []
            let text = media.isEmpty ? "Plain message \(i) between service rows" : ""
            return StoreMessage(id: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil,
                                groupingKey: nil, threadId: nil, timestamp: timestamp(i), flags: author == selfId ? [] : [.Incoming], tags: [],
                                globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: text, attributes: [], media: media)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([groupId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count - 5, maxOutgoingReadId: count, maxKnownId: count, count: 5, markedUnread: false)]])
        transaction.removeHole(peerId: groupId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }
}
#endif
