#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum ChatLoomDrawnServiceCardsLab {
    static let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_340))
    static let count: Int32 = 36
    static let base: Int32 = 1_700_000_000

    static func timestamp(_ i: Int32) -> Int32 {
        base + (i / 6) * 86_400 + (i % 6) * 600
    }

    static func action(_ i: Int32) -> TelegramMediaAction? {
        switch i % 9 {
        case 0: return TelegramMediaAction(action: .phoneCall(callId: Int64(i), discardReason: nil, duration: 125, isVideo: false))
        case 1: return TelegramMediaAction(action: .phoneCall(callId: Int64(i), discardReason: .missed, duration: nil, isVideo: false))
        case 2: return TelegramMediaAction(action: .phoneCall(callId: Int64(i), discardReason: .busy, duration: nil, isVideo: true))
        case 3: return TelegramMediaAction(action: .suggestedBirthday(TelegramBirthday(day: 14, month: 3, year: i % 2 == 0 ? 1994 : nil)))
        case 4: return TelegramMediaAction(action: .copyProtectionRequest(hasExpired: false, previousValue: false, newValue: true))
        case 5: return TelegramMediaAction(action: .suggestedPostApprovalStatus(status: .rejected(reason: .generic, comment: i % 2 == 0 ? "Not this week" : nil)))
        case 6: return TelegramMediaAction(action: .phoneCall(callId: Int64(i), discardReason: nil, duration: 3_725, isVideo: true))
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
        if transaction.getPeer(peerId) != nil, transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud) != nil {
            return
        }
        transaction.updatePeersInternal([ChatBubbleLoomBench.user(peerId.id._internalGetInt64Value(), "Cards", "Lab")], update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        let messages = (1 ... count).map { i -> StoreMessage in
            let author = i % 2 == 0 ? selfId : peerId
            let media: [Media] = action(i).map { [$0] } ?? []
            let text = media.isEmpty ? "Plain message \(i) between service cards" : ""
            return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: i), customStableId: nil, globallyUniqueId: nil,
                                groupingKey: nil, threadId: nil, timestamp: timestamp(i), flags: author == selfId ? [] : [.Incoming], tags: [],
                                globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: text, attributes: [], media: media)
        }
        _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count, maxKnownId: count, count: 0, markedUnread: false)]])
        transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
    }
}
#endif
