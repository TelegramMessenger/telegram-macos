import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public extension ChatListFilter {
    static func new(excludeIds: [Int32]) -> ChatListFilter {
        var id = Int32.random(in: 2 ... 254)
        while excludeIds.contains(id) { id = Int32.random(in: 2 ... 254) }
        return .filter(id: id, title: .init(text: "", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }
}

public struct ChatListFoldersSettings: Codable {

    public let sidebar: Bool
    public let interacted: Bool
    public static var defaultValue: ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: false, interacted: false)
    }

    public init(sidebar: Bool, interacted: Bool) {
        self.sidebar = sidebar
        self.interacted = interacted
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.sidebar = try container.decode(Int32.self, forKey: "t") == 1
        self.interacted = try container.decodeIfPresent(Int32.self, forKey: "i") == 1
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(Int32(self.sidebar ? 1 : 0), forKey: "t")
        try container.encode(Int32(self.interacted ? 1 : 0), forKey: "i")
    }

    public func withUpdatedSidebar(_ sidebar: Bool) -> ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: sidebar, interacted: self.interacted)
    }
    public func withUpdatedSidebarInteracted(_ interacted: Bool) -> ChatListFoldersSettings {
        return ChatListFoldersSettings(sidebar: self.sidebar, interacted: interacted)
    }
}

public func chatListFolderSettings(_ postbox: Postbox) -> Signal<ChatListFoldersSettings, NoError> {
    return postbox.preferencesView(keys:  [ApplicationSpecificPreferencesKeys.chatListSettings]) |> map { view in
        return view.values[ApplicationSpecificPreferencesKeys.chatListSettings]?.get(ChatListFoldersSettings.self) ?? ChatListFoldersSettings.defaultValue
    }
}

public func updateChatListFolderSettings(_ postbox: Postbox, _ f: @escaping(ChatListFoldersSettings) -> ChatListFoldersSettings) -> Signal<Never, NoError> {
    return postbox.transaction { transaction in
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatListSettings, { entry in
            let current = entry?.get(ChatListFoldersSettings.self) ?? ChatListFoldersSettings.defaultValue
            let updated = f(current)
            return PreferencesEntry(updated)
        })
    } |> ignoreValues
}

public struct ChatListFolders : Equatable {
    public let list: [ChatListFilter]
    public let sidebar: Bool
    public let showTags: Bool
    public init(list: [ChatListFilter], sidebar: Bool, showTags: Bool) {
        self.list = list
        self.sidebar = sidebar
        self.showTags = showTags
    }

    public var isEmpty: Bool {
        return list.isEmpty || (list.count == 1 && list[0] == .allChats)
    }
}

public func chatListFilterPreferences(engine: TelegramEngine) -> Signal<ChatListFolders, NoError> {
    let showTags = engine.data.subscribe(TelegramEngine.EngineData.Item.ChatList.FiltersDisplayTags())

    return combineLatest(engine.peers.updatedChatListFilters(), chatListFolderSettings(engine.account.postbox), showTags) |> map {
        return ChatListFolders(list: $0, sidebar: $1.sidebar, showTags: $2)
    }
}
