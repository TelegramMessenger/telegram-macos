import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore

func settingsSearchRecentItemKey(_ value: Int64) -> EngineMemoryBuffer {
    EngineMemoryBuffer(data: Data((0 ..< 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }))
}

func settingsSearchRecentItemValue(_ key: EngineMemoryBuffer) -> Int64 {
    key.makeData().prefix(8).reversed().reduce(0) { $0 << 8 | Int64($1) }
}

private let recentSettings = ApplicationSpecificOrderedItemListCollectionId.settingsSearchRecentItems
private final class RecentSettingsSearchQueryItem: Codable {
    init() {
    }

    init(from decoder: Decoder) throws {
    }

    func encode(to encoder: Encoder) throws {
    }
}

extension TelegramEngine {
    func addRecentSettingsSearchItem(_ item: SettingsSearchableItemId) {
        _ = orderedLists.addOrMoveToFirstPosition(collectionId: recentSettings, id: settingsSearchRecentItemKey(item.index),
            item: RecentSettingsSearchQueryItem(), removeTailIfCountExceeds: 100).start()
    }

    func clearRecentSettingsSearchItems() {
        _ = orderedLists.clear(collectionId: recentSettings).startStandalone()
    }

    func settingsSearchRecentItems() -> Signal<[SettingsSearchableItemId], NoError> {
        data.subscribe(EngineData.Item.OrderedLists.ListItems(collectionId: recentSettings)) |> map { entries in
            entries.compactMap { entry in
                let id = SettingsSearchableItemId(index: settingsSearchRecentItemValue(entry.id))
                return id == .appearance(6) ? .appearance(7) : id
            }
        }
    }
}
