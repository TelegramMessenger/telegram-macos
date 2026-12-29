import AppAnalytics
import ChatModeTypes
import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public extension ChatInteraction {
    func showCalendar(at current: Date, before: () -> Void = {}) -> Bool {
        let context = interactionContext, location = chatLocation
        let hideHistory = location.threadId != nil || peerId.namespace == Namespaces.Peer.SecretChat || HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId)
        var state: [String: Value] = ["peerId": .string(hideHistory ? "" : String(peerId.toInt64())), "initialDate": .int(Int(current.timeIntervalSince1970)), "canSelectInitially": .bool(!hideHistory && peerId.namespace == Namespaces.Peer.CloudUser)]
        if LoomSkinHost.token("chatDateCalendar", screen: "calendar.modal") == 1 {
            let range = calendarBounds()
            if let first = range.first { state["earliest"] = .int(Int(Double(first) - context.timeDifference)) }
            if let last = range.last { state["latest"] = .int(Int(Double(last) - context.timeDifference)) }
        }
        guard let calendar = LoomScreens.modal("calendar.modal", context: context, state: state, onResult: { [weak self] value in
            guard let self, self.chatLocation == location, let seconds = value.asInt else { return }
            self.jumpToDate(Date(timeIntervalSince1970: TimeInterval(seconds)))
        }) else { return false }
        before()
        return LoomScreens.present(calendar, for: context.window)
    }

    func showLocationPicker(morphRegion: (() -> ModalMorphRegion?)? = nil, select: ((TelegramMediaMap) -> Void)? = nil) {
        LoomScreens.present(LoomScreens.modal("location.picker", context: interactionContext, native: ["interaction": self, "analyticsContext": captureAnalyticsContext(), "select": select as Any]), for: interactionContext.window, morphRegion: morphRegion)
    }

    func showPoll(_ source: ChatPollSource, morphRegion: (() -> ModalMorphRegion?)? = nil) {
        LoomScreens.present("poll.new", context: interactionContext, native: ["interaction": self, "source": source, "isChannel": presentation.mainPeer?.isChannel ?? false], source: morphRegion.map(LoomModalSource.region) ?? .automatic)
    }

    func showChecklist(_ source: ChatTodoSource, morphRegion: (() -> ModalMorphRegion?)? = nil) {
        LoomScreens.present("poll.newtodo", context: interactionContext, native: ["interaction": self, "source": source], source: morphRegion.map(LoomModalSource.region) ?? .automatic)
    }

    func selectLocation(analyticsContext: AnalyticsContext, _ select: @escaping (TelegramMediaMap) -> Void) {
        let context = interactionContext
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            let selected: (TelegramMediaMap) -> Void = { map in
                withChatPresentation(context, context.peerId, inherited: origin) { _ in select(map) }
            }
            LoomScreens.present("location.picker", context: context, state: ["destination": "select"], native: ["interaction": self, "analyticsContext": origin, "select": selected], window: context.window)
        }
    }
}

public func showCollectibleGift(_ gift: StarGift.UniqueGift, transaction: StarsContext.State.Transaction? = nil, purpose: Star_TransactionPurpose? = nil, context: any AccountContextProtocol, morphRegion: (() -> ModalMorphRegion?)? = nil) {
    LoomScreens.present(LoomScreens.modal("stars.gift.nft", context: context, native: ["gift": StarGift.unique(gift), "transaction": transaction as Any, "purpose": purpose as Any]), for: context.window, morphRegion: morphRegion)
}

public func showGiftTransaction(_ transaction: StarsContext.State.Transaction, from peer: EnginePeer?, purpose: Star_TransactionPurpose = .payment, reference: StarGiftReference? = nil, context: any AccountContextProtocol) {
    LoomScreens.present("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["peer": peer as Any, "transaction": transaction, "purpose": purpose, "reference": reference as Any], window: context.window)
}

public func showProxy(_ server: ProxyServerSettings, context: any AccountContextProtocol) {
    LoomScreens.present("proxy.alert", context: context, state: ["server": LoomAppDataAccountBackend.proxyServerRecord(server)], style: .alert)
}

public func showPaymentReceipt(_ messageId: EngineMessage.Id, invoice: TelegramMediaInvoice, context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil) {
    LoomScreens.open("payments.receipt", context: context, state: ["messageId": .int(Int(messageId.id))], native: ["peerId": messageId.peerId, "invoice": invoice, "analyticsContext": analyticsContext as Any], window: context.window)
}

public extension AccountContextProtocol {
    func bindLoomTransfers(resource: @escaping (String) -> EngineRawMediaResource?, play: ((String) -> Void)? = nil, fetch: ((String, Bool) -> Void)? = nil) -> (key: String, close: () -> Void) {
        (self as? any LoomAppDataAccountProviding)?.loomAppData.bindTransfers(resource: resource, play: play, fetch: fetch) ?? ("", {})
    }
}

public func chatTopicSnapshot(items: [EngineChatList.Item], peer: EngineRawPeer?, monochrome: Bool, media: (EngineChatList.Item, Int64) -> String?) -> LoomRecord {
    LoomAppDataAccountBackend.topicSnapshot(items, peer: peer, monochrome: monochrome, title: { $0.displayTitle }, pin: { $0.chatListIndex.pinningIndex }, media: media)
}

public func hiddenChatsVisibleHistory(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64?, floor: Int32) -> Signal<[EngineRawMessage], NoError> {
    let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
    return combineLatest(context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: threadId), index: .upperBound, anchorIndex: .upperBound, count: 32, fixedCombinedReadStates: nil) |> filter { !$0.0.isLoading }, hiddenChatsContext.mainMessages(peerId: peerId))
    |> map { view, main -> [EngineRawMessage] in
        var ids = Set<EngineMessage.Id>()
        return (view.0.entries.map(\.message) + main.map { $0._asMessage() }.filter { threadId == nil || $0.threadId == threadId }).filter { message in
            return hiddenChatsContext.isVisibleWithoutHistory(message.id, timestamp: message.timestamp, floor: floor) && ids.insert(message.id).inserted
        }
    }
}
