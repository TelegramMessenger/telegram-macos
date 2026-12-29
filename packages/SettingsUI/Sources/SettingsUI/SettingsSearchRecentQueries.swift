import Foundation
import TelegramEngineBackend
import SwiftSignalKit
import TelegramCore

func settingsSearchRecentItemKey(_ value: Int64) -> EngineMemoryBuffer {
    EngineMemoryBuffer(data: Data((0 ..< 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }))
}

func settingsSearchRecentItemValue(_ key: EngineMemoryBuffer) -> Int64 {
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
        addRecentSettingsSearchEntry(id: settingsSearchRecentItemKey(item.index), item: RecentSettingsSearchQueryItem())
    }

    func settingsSearchRecentItems() -> Signal<[SettingsSearchableItemId], NoError> {
        recentSettingsSearchKeys() |> map { keys in
            keys.compactMap { key in
                let id = SettingsSearchableItemId(index: settingsSearchRecentItemValue(key))
                return id == .appearance(6) ? .appearance(7) : id
            }
        }
    }
}
