import Foundation
import SwiftSignalKit
import TelegramContext
import InAppSettings

public struct SettingsAgentItem: Equatable {
    public let id: Int64
    public let title: String
    public let path: [String]
}

public enum SettingsAgentSearch {
    public static func search<Context: AccountContextProtocol>(context: Context, query: String, limit: Int = 15) -> Signal<[SettingsAgentItem], NoError> {
        return settingsSearchableItems(context: context, archivedStickerPacks: .single(nil), privacySettings: .single(nil))
            |> take(1)
            |> map { items in
                return searchSettingsItems(items: items, query: query).filter { opensScreen($0.id) }.prefix(limit).map { SettingsAgentItem(id: $0.id.index, title: $0.title, path: $0.breadcrumbs) }
            }
    }

    static func opensScreen(_ id: SettingsSearchableItemId) -> Bool {
        switch id {
        case .profile(4), .profile(5):
            return false
        case let .language(index):
            return index == 0
        default:
            return true
        }
    }

    public static func open<Context: AccountContextProtocol>(context: Context, id: Int64) -> Signal<Bool, NoError> {
        return settingsSearchableItems(context: context, archivedStickerPacks: .single(nil), privacySettings: .single(nil))
            |> take(1)
            |> deliverOnMainQueue
            |> map { items in
                guard let item = items.first(where: { $0.id.index == id }), opensScreen(item.id) else {
                    return false
                }
                item.present(context, context.bindings.rootNavigation(), { presentation, controller in
                    if case .push = presentation, let controller {
                        context.bindings.rootNavigation().push(controller)
                    }
                })
                return true
            }
    }
}
