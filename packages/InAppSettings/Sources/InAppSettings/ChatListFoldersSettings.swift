import Foundation
import SwiftSignalKit
import TelegramCore

public extension ChatListFilter {
    static func new(excludeIds: [Int32]) -> ChatListFilter {
        var id = Int32.random(in: 2 ... 254)
        while excludeIds.contains(id) { id = Int32.random(in: 2 ... 254) }
        return .filter(id: id, title: .init(text: "", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }
}

public struct ChatListFoldersSettings: Codable, SettingsRecord {

    public var sidebar: Bool
    public var interacted: Bool
    public static let defaultValue = ChatListFoldersSettings(sidebar: false, interacted: false)
}

extension ChatListFoldersSettings {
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
}

public func chatListFolderSettings(_ engine: TelegramEngine) -> Signal<ChatListFoldersSettings, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatListSettings))
    |> map { $0?.get(ChatListFoldersSettings.self) ?? ChatListFoldersSettings.defaultValue }
}

public func updateChatListFolderSettings(_ engine: TelegramEngine, _ f: @escaping(ChatListFoldersSettings) -> ChatListFoldersSettings) -> Signal<Never, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.chatListSettings) {
        EnginePreferencesEntry(f($0?.get(ChatListFoldersSettings.self) ?? .defaultValue))
    }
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

    return combineLatest(engine.peers.updatedChatListFilters(), chatListFolderSettings(engine), showTags) |> map {
        return ChatListFolders(list: $0, sidebar: $1.sidebar, showTags: $2)
    }
}
