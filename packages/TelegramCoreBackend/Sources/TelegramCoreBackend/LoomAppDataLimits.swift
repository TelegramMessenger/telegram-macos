import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func publicChannelsAtLimit() -> Signal<[EnginePeer], NoError> {
        engine.peers.channelAddressNameAssignmentAvailability(peerId: nil) |> mapToSignal { [engine, hooks] result in
            guard case .addressNameLimitReached = result else { return .single([]) }
            return combineLatest(engine.peers.adminedPublicChannels(), hooks.visibility) |> map { list, visibility in list.map(\.peer).filter { visibility.isVisible($0.id) } }
        }
    }
    func limitUsage(_ kind: String, group: Int) -> AppDataSignal {
        let count: Signal<Int?, NoError>
        switch kind {
        case "pinned": count = engine.loomPinnedChatCount(PeerGroupId(rawValue: Int32(group))) |> map(Optional.init)
        case "folders": count = engine.peers.updatedChatListFilters() |> take(1) |> map { Optional($0.count) }
        case "savedGifs": count = engine.loomOrderedListCount(Namespaces.OrderedItemList.CloudRecentGifs) |> map(Optional.init)
        case "favedStickers": count = engine.loomOrderedListCount(Namespaces.OrderedItemList.CloudSavedStickers) |> map(Optional.init)
        case "publicLinks": count = .single(nil) |> then(publicChannelsAtLimit() |> map { Optional($0.count) })
        default: count = .single(nil)
        }
        return count |> map { LoomAppDataUpdate(LoomAppData.limitUsage(kind: kind, count: $0)) }
    }
}

extension TelegramEngine {
    func loomOrderedListCount(_ id: Int32) -> Signal<Int, NoError> {
        account.postbox.itemCollectionsView(orderedItemListCollectionIds: [id], namespaces: [Namespaces.ItemCollection.CloudStickerPacks], aroundIndex: nil, count: 100)
        |> take(1) |> map { $0.orderedItemListsViews[0].items.count }
    }
    func loomPinnedChatCount(_ group: PeerGroupId) -> Signal<Int, NoError> { account.postbox.transaction { $0.getPinnedItemIds(groupId: group).count } }
}
