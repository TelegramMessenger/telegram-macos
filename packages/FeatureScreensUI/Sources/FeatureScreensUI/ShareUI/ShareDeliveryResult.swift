import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum SharePickerResult: String, Hashable {
    case draftPrepared, destinationReady, sourceUnavailable, targetUnavailable, accepted, partiallyAccepted, rejected, unknown, cancelled, dispatched
    init(deliveries: [ShareRecipientDelivery]) {
        let statuses = deliveries.map(\.status)
        if statuses.isEmpty || statuses.contains(.notAttempted) { self = .unknown; return }
        switch aggregateDeliveryStatus(statuses) {
        case .accepted: self = .accepted
        case .partial: self = .partiallyAccepted
        case .rejected: self = .rejected
        case .unknown, .notAttempted: self = .unknown
        }
    }
}

enum ShareDeliveryStatus: Equatable { case accepted, partial, rejected, unknown, notAttempted }

private func aggregateDeliveryStatus(_ statuses: [ShareDeliveryStatus]) -> ShareDeliveryStatus {
    if statuses.contains(.unknown) { return .unknown }
    if statuses.allSatisfy({ $0 == .notAttempted }) { return .notAttempted }
    if statuses.allSatisfy({ $0 == .accepted }) { return .accepted }
    return statuses.contains(.partial) || statuses.contains(.accepted) ? .partial : .rejected
}

struct ShareDeliveryPart: Equatable {
    let expectedCount: Int, acceptedCount: Int?, messageIds: [MessageId]
    init(expectedCount: Int, result: [MessageId?]?) {
        self.expectedCount = expectedCount
        let ids = result?.compactMap { $0 } ?? []
        self.messageIds = ids
        self.acceptedCount = expectedCount > 0 && result?.count == expectedCount ? ids.count : nil
    }
    var status: ShareDeliveryStatus {
        guard expectedCount > 0 else { return .notAttempted }
        guard let acceptedCount else { return .unknown }
        return acceptedCount == expectedCount ? .accepted : (acceptedCount == 0 ? .rejected : .partial)
    }
}

struct ShareRecipientDelivery: Equatable {
    let peerId: PeerId, comment: ShareDeliveryPart?, content: ShareDeliveryPart
    var status: ShareDeliveryStatus { aggregateDeliveryStatus(([content] + (comment.map { [$0] } ?? [])).map(\.status)) }
}

enum ShareMessageDeliveryState {
    case pending, delivered, failed(PendingMessageFailureReason?)
    init(flags: MessageFlags?, failureReason: PendingMessageFailureReason?) {
        if flags?.contains(.Failed) == true { self = .failed(failureReason) }
        else if flags?.contains(.Unsent) == true { self = .pending }
        else { self = .delivered }
    }
}

struct ShareMessageDeliveryOutcome { let id: MessageId, failed: Bool, failureReason: PendingMessageFailureReason? }

func shareAwaitMessageDelivery(ids: [MessageId], status: @escaping (MessageId) -> Signal<ShareMessageDeliveryState, NoError>) -> Signal<[ShareMessageDeliveryOutcome], NoError> {
    var seen = Set<MessageId>()
    let uniqueIds = ids.filter { seen.insert($0).inserted }
    guard !uniqueIds.isEmpty else { return .single([]) }
    let outcomes = uniqueIds.map { id in
        status(id) |> mapToSignal { state -> Signal<ShareMessageDeliveryOutcome, NoError> in
            switch state {
            case .pending: return .complete()
            case .delivered: return .single(.init(id: id, failed: false, failureReason: nil))
            case let .failed(reason): return .single(.init(id: id, failed: true, failureReason: reason))
            }
        } |> take(1)
    }
    return combineLatest(outcomes) |> take(1)
}

func shareObserveDelivery(_ deliveries: [ShareRecipientDelivery], context: any AccountContextProtocol) {
    let ids = deliveries.flatMap { ($0.comment?.messageIds ?? []) + $0.content.messageIds }
    guard !ids.isEmpty else { return }
    let outcomes = shareAwaitMessageDelivery(ids: ids) { id in
        combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: id)), context.account.pendingMessageManager.pendingMessageStatus(id))
        |> map { ShareMessageDeliveryState(flags: $0?.flags, failureReason: $1.1) }
    }
    _ = (outcomes |> deliverOnMainQueue).startStandalone(next: { outcomes in
        let failed = outcomes.filter(\.failed)
        guard !failed.isEmpty else { return }
        _ = context.engine.messages.deleteMessagesInteractively(messageIds: failed.map(\.id), type: .forEveryone).startStandalone()
        let refusal = shareRefusal(failed)
        _ = (context.engine.data.get(EngineDataList(refusal.peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> deliverOnMainQueue).startStandalone(next: { peers in
            let text: String
            switch refusal.reason {
            case .slowmodeActive: text = L.chat.sendMessageSlowmodeError
            case .flood: text = L.chat.sendMessageErrorFlood
            default: text = L.share.incompleteDelivery
            }
            LoomAppUI.info(text, title: peers.compactMap { $0?.debugDisplayTitle }.joined(separator: ", "), for: context.window)
        })
    })
}

func shareRefusal(_ failed: [ShareMessageDeliveryOutcome]) -> (peerIds: [PeerId], reason: PendingMessageFailureReason?) {
    var seen = Set<PeerId>()
    let peerIds = failed.map(\.id.peerId).filter { seen.insert($0).inserted }
    let reason = failed.first?.failureReason
    return (peerIds, failed.allSatisfy { $0.failureReason == reason } ? reason : nil)
}

func shareFirstResult<Value, Failure>(_ signal: Signal<Value, Failure>, or fallback: Value) -> Signal<Value, Failure> {
    Signal { subscriber in
        var received = false
        return (signal |> take(1) |> deliverOnMainQueue).start(next: {
            received = true
            subscriber.putNext($0)
        }, error: subscriber.putError, completed: {
            if !received { subscriber.putNext(fallback) }
            subscriber.putCompletion()
        })
    }
}
