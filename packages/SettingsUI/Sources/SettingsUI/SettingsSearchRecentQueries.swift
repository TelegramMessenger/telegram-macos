import Foundation
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramCore

func settingsSearchRecentItemKey(_ value: Int64) -> MemoryBuffer {
    MemoryBuffer(data: Data((0 ..< 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }))
}

func settingsSearchRecentItemValue(_ key: MemoryBuffer) -> Int64 {
    key.makeData().prefix(8).reversed().reduce(0) { $0 << 8 | Int64($1) }
}

final class RecentSettingsSearchQueryItem: Codable {
    init() {
    }
    
    init(from decoder: Decoder) throws {
    }
    
    func encode(to encoder: Encoder) throws {
    }
}

extension TelegramEngine {
    func addRecentSettingsSearchItem(_ item: SettingsSearchableItemId) {
        let postbox = account.postbox
        let _ = (postbox.transaction { transaction in
            if let entry = CodableEntry(RecentSettingsSearchQueryItem()) {
                transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems, item: OrderedItemListEntry(id: settingsSearchRecentItemKey(item.index), contents: entry), removeTailIfCountExceeds: 100)
            }
        }).start()
    }

    public func clearRecentSettingsSearchItems() {
        let postbox = account.postbox
        let _ = (postbox.transaction { transaction -> Void in
            transaction.replaceOrderedItemListItems(collectionId: ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems, items: [])
        }).start()
    }

    func settingsSearchRecentItems() -> Signal<[SettingsSearchableItemId], NoError> {
        let postbox = account.postbox
        return postbox.combinedView(keys: [.orderedItemList(id: ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems)])
        |> mapToSignal { view -> Signal<[SettingsSearchableItemId], NoError> in
            return postbox.transaction { _ -> [SettingsSearchableItemId] in
                let view = view.views[.orderedItemList(id: ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems)] as? OrderedItemListView
                return view?.items.compactMap { item in
                    let id = SettingsSearchableItemId(index: settingsSearchRecentItemValue(item.id))
                    return id == .appearance(6) ? .appearance(7) : id
                } ?? []
            }
        }
    }
}
